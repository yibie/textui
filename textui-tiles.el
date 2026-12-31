;;; textui-tiles.el --- Retained columns of interactive text tiles -*- lexical-binding: t; -*-

;; Copyright (C) 2026 chenyibin
;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A bounded collection for multi-column selectors, dashboards and browsers.
;; Static text layouts only: no native controls, actions or refresh regions
;; inside tiles.  Applications own data, actions and permanent selection IDs.

;;; Code:

(require 'cl-lib)
(require 'textui)

(defface textui-tiles-current
  '((t :inherit highlight))
  "Highlight applied across the selected tile."
  :group 'textui)

(defvar-local textui-tiles-min-width 24
  "Preferred minimum column width, in cells.")
(defconst textui-tiles--header-key (make-symbol "header")
  "Private namespace for column header cache keys.")

(defvar-local textui-tiles--columns nil)
(defvar-local textui-tiles--location nil)
(defvar-local textui-tiles--left 0)
(defvar-local textui-tiles--offsets nil)
(defvar-local textui-tiles--bounds nil)
(defvar-local textui-tiles--positions nil)
(defvar-local textui-tiles--cache nil)
(defvar-local textui-tiles--context nil)
(defvar-local textui-tiles--lines nil)
(defvar-local textui-tiles--highlight nil)
(defvar-local textui-tiles--size nil)
(defvar-local textui-tiles--budget nil)

(defun textui-tiles-selected ()
  "Return the selected tile ID, or nil for an empty column."
  (when textui-tiles--positions
    (gethash textui-tiles--location textui-tiles--positions)))

(defun textui-tiles-location ()
  "Return the zero-based selection (COLUMN . ROW), or nil for no columns."
  (copy-tree textui-tiles--location))

(defun textui-tiles-bounds (id)
  "Return visible geometry for ID, or nil outside the viewport.
The :x and :y keys are zero-based cell and line offsets.  :width and :height
are in cells and lines.  :spans lists half-open buffer ranges per line."
  (when textui-tiles--bounds (copy-tree (gethash id textui-tiles--bounds))))

(defun textui-tiles-hit-test (position)
  "Return the tile ID at buffer POSITION, including padding, or nil."
  (when (and (integer-or-marker-p position) (<= (point-min) position)
             (< position (point-max)))
    (get-text-property position 'textui-tiles-id)))

(defun textui-tiles--unhighlight ()
  "Remove only this view's selection."
  (mapc #'delete-overlay textui-tiles--highlight)
  (setq textui-tiles--highlight nil))

(defun textui-tiles--select (location)
  "Highlight LOCATION without laying out or rewriting text."
  (textui-tiles--unhighlight)
  (setq textui-tiles--location location)
  (let ((spans (plist-get (textui-tiles-bounds (textui-tiles-selected)) :spans)))
    (goto-char (or (caar spans) (point-min)))
    (dolist (span spans)
      (let ((overlay (make-overlay (car span) (cdr span))))
        (overlay-put overlay 'face 'textui-tiles-current)
        (push overlay textui-tiles--highlight)))))

(defun textui-tiles--static-p (element)
  "Check that ELEMENT describes only static text layouts."
  (and (not (plist-get (plist-get element :layout) :refresh-id))
       (pcase (plist-get element :type)
         (:text t)
         ((or :flex :grid)
          (cl-every #'textui-tiles--static-p (plist-get element :children))))))

(defun textui-tiles--layout (entry width cache)
  "Return ENTRY lines at WIDTH, retaining the rendered template in CACHE."
  (let* ((id (car entry))
         (element (cdr entry))
         (prior (and textui-tiles--cache (gethash id textui-tiles--cache))))
    (when (or (null id) (gethash id cache))
      (error "Missing or duplicate visible tile ID: %S" id))
    (unless (and prior (equal-including-properties element (car prior)))
      (unless (textui-tiles--static-p element)
        (error "Tiles support only static text, flex and grid: %S" element))
      ;; No frame-relative location IDs: the whole tile owns focus.  Pad
      ;; each row once, not once per prefix of every enclosing row.
      (let* ((spec (car (textui--prepare-frame (list element) t)))
             (lines (textui--render-spec spec width)))
        (setq prior
              (cons element
                    (cl-loop for line in lines
                             collect (textui--pixel-pad-right line width))))))
    (puthash id prior cache)
    (cdr prior)))

(defun textui-tiles--lane (column number top options)
  "Lay out COLUMN NUMBER starting at TOP according to viewport OPTIONS."
  (pcase-let* ((`(,width ,height ,location ,cache ,positions) options)
               (wanted (if (eq number (car location)) (cdr location) top))
               (count (plist-get column :count))
               (start (if (<= top wanted (+ top (max 0 (1- height))))
                          top wanted))
               (index start)
               (heading (textui-tiles--layout
                         (cons (cons textui-tiles--header-key number)
                               (plist-get column :header)) width cache))
               (room (max 1 (- height (length heading) 1)))
               (used 0) (queue nil))
    ;; Retain whole variable-height items.  Shift only the active lane
    ;; when its next item no longer fits.  Long jumps never walk the gap.
    (while (and (< index count)
                (or (<= index wanted) (< used room)))
      (let* ((entry (funcall (plist-get column :item) index))
             (lines (textui-tiles--layout entry width cache))
             (cost (1+ (length lines))))
        (if (and (> index wanted) (> (+ used (length lines)) room))
            (setq index count)
          (while (and queue (> (+ used (length lines)) room))
            (cl-decf used (1+ (length (cdar queue))))
            (pop queue)
            (cl-incf start))
          (setq queue (nconc queue (list (cons (car entry) lines))))
          (cl-incf used cost)
          (cl-incf index))))
    (let (rows)
      (dolist (line heading)
        (push (cons nil line) rows))
      (push nil rows)
      (cl-loop for (id . lines) in queue for row from start do
               (puthash (cons number row) id positions)
               (dolist (line lines)
                 (push (cons id line) rows))
               (push nil rows))
      (cons start (vconcat (nreverse rows))))))

(defun textui-tiles--compose (lanes width bounds)
  "Compose LANES at WIDTH and record global buffer spans in BOUNDS."
  (let ((blank (make-string width ?\s))
        (position 1)
        (height (cl-loop for lane in lanes maximize (length lane))))
    (cl-loop
     for y below (or height 0) collect
     (let (parts)
       (cl-loop
        for lane in lanes for x from 0 by (+ width 2)
        for entry = (and (< y (length lane)) (aref lane y))
        for id = (car entry) for line = (or (cdr entry) blank)
        do
        (when parts
          (push "  " parts)
          (cl-incf position 2))
        (when id
          (let ((info (or (gethash id bounds)
                          (puthash id (list :x x :y y :width width
                                            :height 0 :spans nil) bounds))))
            (cl-incf (plist-get info :height))
            (push (cons position (+ position (length line)))
                  (plist-get info :spans))))
        (push (if id (propertize line 'textui-tiles-id id
                                 'mouse-face 'highlight) line) parts)
        (cl-incf position (length line)))
       (cl-incf position)
       (apply #'concat (nreverse parts))))))

(defun textui-tiles--commit (lines)
  "Replace only changed complete LINES of the previous composition."
  (let ((inhibit-read-only t)
        (old textui-tiles--lines))
    (goto-char (point-min))
    (dolist (line lines)
      (if (and old (equal-including-properties (car old) line))
          (forward-line 1)
        (when old (delete-region (point) (line-beginning-position 2)))
        (let ((start (point)))
          (insert line "\n")
          (textui--apply-surfaces start (point))))
      (pop old))
    (delete-region (point) (point-max))
    (setq textui-tiles--lines lines)
    (set-buffer-modified-p nil)))

(defun textui-tiles--dimensions ()
  "Return available width and height of the narrowest visible viewport."
  (let ((windows (get-buffer-window-list (current-buffer) nil t)))
    (cons (or (textui--visible-width (current-buffer))
              (1- (window-body-width)))
          (if windows (cl-loop for w in windows minimize (window-body-height w))
            (window-body-height)))))

(defun textui-tiles--pixel-budget (lines)
  "Estimate a smaller row budget if LINES exceed the GUI viewport.
CJK fallback fonts can be taller than the canonical frame line."
  (when-let* ((window (get-buffer-window))
              ((display-graphic-p (window-frame window)))
              ((> lines 1))
              (available (window-body-height window t))
              (height (cdr (window-text-pixel-size window nil t)))
              ((> height available)))
    (max 1 (floor (* available (1- lines)) height))))

(defun textui-tiles--draw (columns location offsets &optional retry)
  "Display COLUMNS at LOCATION using candidate per-column OFFSETS.
RETRY allows one correction for tall fonts without a resize loop."
  (when (or (buffer-narrowed-p) buffer-file-name)
    (user-error "Cannot refresh a narrowed or file-backed tile view"))
  (let* ((size (textui-tiles--dimensions))
         (count (length columns))
         (visible (min count (max 1 (/ (+ 2 (car size))
                                       (+ 2 textui-tiles-min-width)))))
         (width (max 1 (- (/ (+ 2 (car size)) (max 1 visible)) 2)))
         (current (or (car location) 0))
         (left (max 0 (min current (- count visible)
                           (max textui-tiles--left (- (1+ current) visible)))))
         (context (textui--text-layout-context "" width 'greedy 'tiles))
         (cache (make-hash-table :test #'equal))
         (bounds (make-hash-table :test #'equal))
         (positions (make-hash-table :test #'equal))
         (budget (if (and (equal textui-tiles--size size)
                          (equal context textui-tiles--context))
                     textui-tiles--budget (cdr size)))
         (options (list width budget location cache positions))
         (lanes
          (let ((textui-tiles--cache (and (equal context textui-tiles--context)
                                          textui-tiles--cache)))
            (cl-loop for i from left below (+ left visible)
                     for lane = (textui-tiles--lane
                                 (aref columns i) i (aref offsets i) options)
                     do (aset offsets i (car lane))
                     collect (cdr lane))))
         (lines (textui-tiles--compose lanes width bounds)))
    (maphash (lambda (_ info)
               (setf (plist-get info :spans) (nreverse (plist-get info :spans))))
             bounds)
    (textui-tiles--commit lines)
    (setq textui-tiles--context context textui-tiles--cache cache
          textui-tiles--size size textui-tiles--columns columns
          textui-tiles--offsets offsets textui-tiles--left left
          textui-tiles--bounds bounds textui-tiles--positions positions
          textui-tiles--budget budget)
    (if-let* (((not retry))
              (limit (textui-tiles--pixel-budget (length lines)))
              ((< limit budget)))
        (progn
          (setq textui-tiles--budget limit)
          (textui-tiles--draw columns location offsets t))
      (textui-tiles--select location)
      (dolist (window (get-buffer-window-list (current-buffer) nil t))
        (set-window-start window (point-min))))))

(defun textui-tiles-set-columns (columns &optional column row)
  "Install COLUMNS and select zero-based COLUMN and ROW (default zero).
Each column has :header (a static layout), :count and :item.  The latter
takes a zero-based row and returns (ID . ELEMENT).  Give items unique,
non-nil IDs and immutable text, flex or grid layouts.  Providers should
read cached data only.  Empty columns have no selection."
  (unless (derived-mode-p 'textui-tiles-mode)
    (user-error "Not in a tile view"))
  (let* ((data (vconcat columns))
         (col (or column 0))
         (index (or row 0)))
    (unless (and (<= 0 col (max 0 (1- (length data))))
                 (<= 0 index)
                 (< index (if (> (length data) 0)
                              (max 1 (plist-get (aref data col) :count)) 1)))
      (user-error "Selection outside the collection"))
    (textui-tiles--draw data (and (> (length data) 0) (cons col index))
                        (make-vector (length data) 0))))

(defun textui-tiles-refresh ()
  "Recompute the visible tiles without enumerating the collection."
  (interactive)
  (when textui-tiles--columns
    (textui-tiles--draw textui-tiles--columns textui-tiles--location
                        (copy-sequence textui-tiles--offsets))))

(defun textui-tiles-goto (column row)
  "Select zero-based COLUMN and ROW, bringing the tile into view."
  (unless (and (<= 0 column) (< column (length textui-tiles--columns))
               (<= 0 row)
               (< row (max 1 (plist-get (aref textui-tiles--columns column)
                                        :count))))
    (user-error "No tile there"))
  (let ((location (cons column row)))
    (if (gethash location textui-tiles--positions)
        (textui-tiles--select location)
      (textui-tiles--draw textui-tiles--columns location
                          (copy-sequence textui-tiles--offsets)))))

(defun textui-tiles--resize ()
  "Reflow this view only when the viewport changed."
  (when (and textui-tiles--columns (get-buffer-window)
             (not (equal textui-tiles--size (textui-tiles--dimensions))))
    (textui-tiles-refresh)))

(defun textui-tiles--step (dx dy)
  "Move by DX columns and DY rows."
  (unless textui-tiles--location (user-error "No tiles"))
  (let* ((col (+ dx (car textui-tiles--location)))
         (row (+ dy (cdr textui-tiles--location))))
    (when (and (/= dx 0) (<= 0 col) (< col (length textui-tiles--columns)))
      (setq row (min row (max 0 (1- (plist-get (aref textui-tiles--columns col)
                                               :count))))))
    (textui-tiles-goto col row)))

(defun textui-tiles-left ()
  "Select the preceding column."
  (interactive)
  (textui-tiles--step -1 0))

(defun textui-tiles-right ()
  "Select the next column."
  (interactive)
  (textui-tiles--step 1 0))

(defun textui-tiles-up ()
  "Select the preceding item."
  (interactive)
  (textui-tiles--step 0 -1))

(defun textui-tiles-down ()
  "Select the next item."
  (interactive)
  (textui-tiles--step 0 1))

(defun textui-tiles--click (event)
  "Select the tile clicked in EVENT."
  (interactive "e")
  (let ((pos (event-end event)))
    (select-window (posn-window pos))
    (when-let* ((id (textui-tiles-hit-test (posn-point pos))))
      (maphash (lambda (location value)
                 (when (equal id value) (textui-tiles--select location)))
               textui-tiles--positions))))

(defvar-keymap textui-tiles-mode-map
  :parent special-mode-map
  "<left>" #'textui-tiles-left "h" #'textui-tiles-left
  "<right>" #'textui-tiles-right "l" #'textui-tiles-right
  "<up>" #'textui-tiles-up "k" #'textui-tiles-up
  "<down>" #'textui-tiles-down "j" #'textui-tiles-down
  "<wheel-down>" #'textui-tiles-down
  "<wheel-up>" #'textui-tiles-up
  "<mouse-1>" #'textui-tiles--click)

(define-derived-mode textui-tiles-mode special-mode "Tiles"
  "Browse a bounded collection of independently focusable text tiles."
  (setq-local truncate-lines t cursor-type nil)
  (unless buffer-file-name (buffer-disable-undo))
  (add-hook 'window-configuration-change-hook #'textui-tiles--resize nil t)
  (add-hook 'change-major-mode-hook #'textui-tiles--unhighlight nil t))

(provide 'textui-tiles)
;;; textui-tiles.el ends here
