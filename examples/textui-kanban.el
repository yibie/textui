;;; textui-kanban.el --- Synthetic multi-column browser -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run: Emacs -Q -L . -L examples -l textui-kanban -f textui-kanban.
;; All changes affect disposable in-memory data only.

;;; Code:

(require 'cl-lib)
(require 'textui-tiles)

(defvar-local textui-kanban--data nil)

(defconst textui-kanban--titles
  ["整理周末读书笔记" "编辑器布局 · Layout" "图谱里的双向链接"
   "Write the first draft" "看板设计：让长标题自然换行并保留中文标点"
   "回看本月计划" "Filter notes by topic" "沿河散步的路线"])

(defface textui-kanban-card
  '((((background dark)) :background "#28313d")
    (t :background "#ebedf2"))
  "Surface of a demo card."
  :group 'textui)

(defun textui-kanban--card (id)
  "Return a synthetic card for ID."
  (cons id
        (list :type :flex :direction :column :gap 0 :padding 1
              :face 'textui-kanban-card
              :children
              (list
               (list :type :text :wrap 'greedy :align 'left
                     :value (propertize (aref textui-kanban--titles (% id 8))
                                        'face 'bold))
               (list :type :text :wrap 'greedy :align 'left
                     :value (propertize (format "M%04d   /   %s" id
                                                (if (zerop (% id 3))
                                                    "写作" "Product"))
                                        'face 'shadow))))))

(defun textui-kanban--draw (column row)
  "Display the demo with COLUMN and ROW selected."
  (textui-tiles-set-columns
   (cl-loop
    for data across textui-kanban--data for col from 0
    collect
    (let ((items data)
          (name (pcase col (0 "Inbox") (1 "Doing") (2 "Done")
                       (_ (format "Lane %d" (1+ col))))))
      (list :count (length items)
            :header (list :type :text :align 'left :wrap 'greedy
                          :value (propertize (format " %s   %d" name (length items))
                                             'face 'font-lock-keyword-face))
            :item (lambda (i) (textui-kanban--card (aref items i))))))
   column row))

(defun textui-kanban-move ()
  "Move the selected example to the top of the next lane."
  (interactive)
  (let* ((id (or (textui-tiles-selected) (user-error "Empty column")))
         (from (car (textui-tiles-location)))
         (to (% (1+ from) (length textui-kanban--data))))
    (aset textui-kanban--data from (cl-remove id (aref textui-kanban--data from)))
    (aset textui-kanban--data to (vconcat (vector id) (aref textui-kanban--data to)))
    (textui-kanban--draw to 0)))

(defvar-keymap textui-kanban--mode-map
  :parent textui-tiles-mode-map
  "m" #'textui-kanban-move)

(define-derived-mode textui-kanban--mode textui-tiles-mode "Kanban demo"
  "Use arrows to browse and m to move an in-memory card to the next column."
  (setq-local header-line-format "  Kanban    /    Arrows: browse    m: move    q: quit"))

;;;###autoload
(defun textui-kanban (&optional count columns)
  "Open COUNT synthetic cards in COLUMNS lanes, defaulting to 1000 and 3."
  (interactive (when current-prefix-arg
                 (list (read-number "Cards: " 1000) (read-number "Lanes: " 3))))
  (let ((n (or count 1000)) (k (or columns 3)))
    (unless (and (natnump n) (integerp k) (>= k 2))
      (user-error "Use a nonnegative card count and at least two lanes"))
    (pop-to-buffer-same-window (generate-new-buffer "*Kanban demo*"))
    (textui-kanban--mode)
    (setq textui-kanban--data
          (vconcat (cl-loop for col below k collect
                            (vconcat (cl-loop for i from col below n by k
                                              collect i)))))
    (textui-kanban--draw 0 0)))

(provide 'textui-kanban)
;;; textui-kanban.el ends here
