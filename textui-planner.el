;;; textui-planner.el --- Bounded timelines and keyboard grids -*- lexical-binding: t; -*-

;; Copyright (C) 2026 chenyibin
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; The caller chooses units (minutes, days, rows) and owns all data.
;; Pack half-open time spans before painting visible rows.  Build a small
;; hit map from the rendered cells instead of scanning the model on motion.

;;; Code:

(require 'cl-lib)
(require 'textui)

(defun textui-planner-pack (intervals limit)
  "Pack INTERVALS into at most LIMIT lanes without mutating the input.
Each input is (START END DATA), excluding END.  Return (PLACED . OVERFLOW)
in stable start order.  Each placement is (START END LANE DATA), with
zero-based lanes.  Overflow contains the original unplaced intervals."
  (unless (natnump limit) (error "Invalid lane count: %s" limit))
  (let ((ends (make-vector limit nil)) placed overflow)
    (dolist (span (cl-stable-sort (copy-sequence intervals) #'< :key #'car))
      (pcase-let ((`(,start ,end ,data) span))
        (unless (< start end) (error "Empty or reversed span: %s" span))
        (if-let* ((lane (cl-position-if (lambda (last) (or (not last) (<= last start))) ends)))
            (progn
              (aset ends lane end)
              (push (list start end lane data) placed))
          (push span overflow))))
    (cons (nreverse placed) (nreverse overflow))))

(defun textui-planner-page (items index size render)
  "Call RENDER only for the page containing INDEX in vector ITEMS.
Pass each item and its absolute index.  Return the first index on the
page, clamped to a valid boundary.  SIZE is positive."
  (unless (and (integerp size) (> size 0)) (error "Invalid page size: %s" size))
  (let* ((count (length items))
         (first (* size (/ (max 0 (min index (1- count))) size))))
    (cl-loop for i from first below (min count (+ first size))
             do (funcall render (aref items i) i))
    first))

(defun textui-planner-cell (label width &optional x)
  "Fit single-line LABEL to WIDTH cells, including GUI pixel padding.
If X is supplied, make the whole cell a navigable target at column X.
Assign application text properties to the returned padded string."
  (unless (and (integerp width) (> width 0)) (error "Invalid cell width: %s" width))
  (let* ((text (replace-regexp-in-string "[\t\r\n]" " " label))
         (fit (truncate-string-to-width text width nil nil "…")))
    (when (> (textui--rendered-string-width fit) width)
      ;; Search on the actual frame.  A fallback font can be wider than
      ;; the canonical two cells even for a single ideograph.
      (let ((low 0) (high width))
        (setq fit "")
        (while (<= low high)
          (let* ((mid (/ (+ low high) 2))
                 (candidate (if (zerop mid) ""
                              (truncate-string-to-width text mid nil nil "…"))))
            (if (> (textui--rendered-string-width candidate) width)
                (setq high (1- mid))
              (setq fit candidate low (1+ mid)))))))
    (let ((result (textui--pixel-pad-right (copy-sequence fit) width)))
      (when x
        (put-text-property 0 (length result) 'textui-planner-cell (cons x width) result))
      result)))

(defun textui-planner-row (label width)
  "Make LABEL a single full-row target of logical WIDTH.
In a truncated buffer no sibling follows this cell.  Leave clipping to
redisplay rather than measuring pixels or adding spaces to the label.
Only an empty LABEL becomes a space, as a target needs some text."
  (propertize (if (string-empty-p label) " "
                (replace-regexp-in-string "[\t\r\n]" " " label))
              'textui-planner-cell (cons 0 width)))

(defun textui-planner-nodes ()
  "Return visible targets in the current grid buffer in reading order.
Each node is (X Y WIDTH POSITION), with zero-based coordinates."
  (save-excursion
    (goto-char (point-min))
    (let ((y 0) nodes)
      (while (not (eobp))
        (let ((end (pos-eol)))
          (while (< (point) end)
            (when-let* ((cell (get-text-property (point) 'textui-planner-cell)))
              (push (list (car cell) y (cdr cell) (point)) nodes))
            (goto-char (next-single-property-change
                        (point) 'textui-planner-cell nil end))))
        (forward-line 1)
        (cl-incf y))
      (nreverse nodes))))

(defun textui-planner-neighbor (nodes from direction)
  "Find a neighbor in NODES starting FROM a node in DIRECTION.
Move left or right on the same row.  Prefer overlapping columns when
moving up or down; use the nearest row within that column."
  (pcase-let ((`(,x ,y ,w ,_) from)
              (vertical (memq direction '(up down)))
              (sign (if (memq direction '(left up)) -1 1))
              (best nil) (score nil))
    (dolist (node nodes)
      (pcase-let* ((`(,nx ,ny ,nw ,_) node)
                   (delta (* sign (if vertical (- ny y) (- nx x)))))
        (when (and (> delta 0) (or vertical (= ny y)))
          (let ((cost (list (if (and (< nx (+ x w)) (< x (+ nx nw))) 0 1)
                            delta (abs (- nx x)))))
            (when (or (not score) (cl-loop for a in cost for b in score
                                           unless (= a b) return (< a b)))
              (setq best node score cost))))))
    best))

(defun textui-planner-region (nodes first last)
  "Return NODES intersecting the rectangle between FIRST and LAST."
  (let ((left (min (car first) (car last)))
        (right (max (+ (car first) (nth 2 first)) (+ (car last) (nth 2 last))))
        (top (min (cadr first) (cadr last)))
        (bottom (max (cadr first) (cadr last))))
    (cl-loop for node in nodes
             when (and (<= top (cadr node) bottom)
                       (< (car node) right) (> (+ (car node) (nth 2 node)) left))
             collect node)))

(provide 'textui-planner)
;;; textui-planner.el ends here
