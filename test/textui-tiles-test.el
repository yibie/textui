;;; textui-tiles-test.el --- Retained collection checks -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; Exercise bounded work and whole-tile targeting without window fixtures.

;;; Code:

(require 'ert)
(require 'textui-tiles)

(defun textui-tiles-test--lane (key count &optional first)
  "Make a test column named KEY of COUNT items with optional FIRST title."
  (list :header (list :type :text :value key)
        :count count
        :item (lambda (index)
                (let ((id (cons key index)))
                  (cons id (list :type :flex :direction :column :padding 1
                                 :children
                                 (list (list :type :text :align 'left
                                             :value (if (and first (zerop index))
                                                        first "汉字 A")))))))))

(ert-deftest textui-tiles-whole-item-and-incremental-layout ()
  (with-temp-buffer
    (textui-tiles-mode)
    (let* ((left (textui-tiles-test--lane "A" 3))
           (right (textui-tiles-test--lane "B" 3))
           (fn (symbol-function 'textui--prepare-frame))
           (calls 0))
      (cl-letf (((symbol-function 'textui--prepare-frame)
                 (lambda (&rest args) (cl-incf calls) (apply fn args))))
        (textui-tiles-set-columns (list left right))
        (let ((tick (buffer-chars-modified-tick))
              (id '("B" . 0)))
          (setq calls 0)
          (textui-tiles-goto 1 0)
          (should (equal id (textui-tiles-selected)))
          (should (= tick (buffer-chars-modified-tick)))
          (should (zerop calls))
          (let ((bounds (textui-tiles-bounds id)))
            (should (= 3 (plist-get bounds :height)))
            (dolist (span (plist-get bounds :spans))
              (should (equal id (textui-tiles-hit-test (car span))))
              (should (equal id (textui-tiles-hit-test (1- (cdr span)))))
              (should-not (textui-tiles-hit-test (cdr span))))))
        (textui-tiles-set-columns
         (list (textui-tiles-test--lane "A" 3 "长标题\n两行") right) 1 0)
        (should (= 1 calls))
        (should (= 4 (plist-get (textui-tiles-bounds '("A" . 0)) :height)))
        (should (= 3 (plist-get (textui-tiles-bounds '("B" . 0)) :height)))
        (textui-invalidate-text-layout-cache)
        (textui-tiles-refresh)
        (should (> calls 1)))
      (should-not (buffer-modified-p))
      (fundamental-mode)
      (should-not (overlays-in (point-min) (point-max))))))

(ert-deftest textui-tiles-bounded-navigation ()
  (with-temp-buffer
    (textui-tiles-mode)
    (textui-tiles-set-columns (list (textui-tiles-test--lane "A" 10000)
                                    (textui-tiles-test--lane "B" 0)))
    (textui-tiles-goto 0 9999)
    (should (equal '("A" . 9999) (textui-tiles-selected)))
    (should (< (buffer-size) 10000))
    (should-error (textui-tiles-goto 0 10000) :type 'user-error)
    (textui-tiles-goto 1 0)
    (should-not (textui-tiles-selected))
    (textui-tiles-set-columns nil)
    (should-not (textui-tiles-selected))))

(ert-deftest textui-tiles-rejects-duplicates-before-display ()
  (with-temp-buffer
    (textui-tiles-mode)
    (let ((col (textui-tiles-test--lane "A" 2)))
      (textui-tiles-set-columns (list col))
      (let ((before (buffer-string)))
        (should-error (textui-tiles-set-columns (list col col)))
        (should (equal-including-properties before (buffer-string)))
        (should (equal '("A" . 0) (textui-tiles-selected)))))))

(ert-deftest textui-tiles-resize-and-scroll-only-visible-columns ()
  (with-temp-buffer
    (textui-tiles-mode)
    (let ((size '(80 . 12)))
      (cl-letf (((symbol-function 'textui-tiles--dimensions) (lambda () size)))
        (textui-tiles-set-columns
         (list (textui-tiles-test--lane "A" 100)
               (textui-tiles-test--lane "B" 100)
               (textui-tiles-test--lane "C" 100)))
        (let ((left (textui-tiles-bounds '("A" . 0))))
          (textui-tiles-goto 1 3)
          (should (equal left (textui-tiles-bounds '("A" . 0))))
          (should-not (textui-tiles-bounds '("B" . 0))))
        (setq size '(28 . 7))
        (textui-tiles-refresh)
        (should (equal (textui-tiles-selected) '("B" . 3)))
        (should-not (textui-tiles-bounds '("A" . 0)))
        (should (= 0 (plist-get (textui-tiles-bounds '("B" . 3)) :x)))
        (textui-tiles-right)
        (should (equal (textui-tiles-selected) '("C" . 3)))
        (setq size '(90 . 16))
        (textui-tiles-refresh)
        (should (textui-tiles-bounds '("A" . 0)))
        (should (textui-tiles-bounds '("C" . 3)))))))

(ert-deftest textui-tiles-reuses-only-identical-attributed-content ()
  (with-temp-buffer
    (textui-tiles-mode)
    (textui-tiles-set-columns
     (list (textui-tiles-test--lane "A" 1 (propertize "Same" 'face 'bold))))
    (textui-tiles-set-columns
     (list (textui-tiles-test--lane "A" 1 (propertize "Same" 'face 'italic))))
    (goto-char (point-min))
    (should (search-forward "Same" nil t))
    (should (eq (get-text-property (1- (point)) 'face) 'italic))
    (let ((buffer-file-name "/never/write.md"))
      (should-error (textui-tiles-refresh) :type 'user-error))
    (should-error
     (textui-tiles-set-columns
      (list (list :header '(:type :text :value "H") :count 1
                  :item (lambda (_) '(item :type push-button :value "B"))))))))

(ert-deftest textui-text-cache-hit-skips-source-attribution ()
  (with-temp-buffer
    (let* ((first (textui--wrap-text "foo bar" 20))
           (fn (symbol-function 'put-text-property))
           (writes 0))
      (cl-letf (((symbol-function 'put-text-property)
                 (lambda (from to property value &optional object)
                   (when (eq property 'textui--text-source-offset) (cl-incf writes))
                   (funcall fn from to property value object))))
        (let ((second (textui--wrap-text "foo bar" 20)))
          (should (equal-including-properties first second))
          (should-not (eq (car first) (car second)))
          (should (zerop writes)))))))

(provide 'textui-tiles-test)
;;; textui-tiles-test.el ends here
