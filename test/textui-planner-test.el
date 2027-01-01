;;; textui-planner-test.el --- Planner primitives -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:
;; The fixtures contain no editor or calendar model.

;;; Code:

(require 'ert)
(require 'textui-planner)

(ert-deftest textui-planner-lanes-use-exclusive-ends ()
  (let ((spans '((2 4 c) (0 2 a) (1 3 b) (1 2 d))))
    (should (equal (textui-planner-pack spans 2)
                   '(((0 2 0 a) (1 3 1 b) (2 4 0 c)) (1 2 d))))
    (should (eq (nth 2 (car spans)) 'c))
    (should (equal (textui-planner-pack '((0 1 a)) 0) '(nil (0 1 a))))
    (should-error (textui-planner-pack '((2 2 x)) 1))))

(ert-deftest textui-planner-page-is-bounded ()
  (let ((items (make-vector 10001 t)) hits)
    (should (= (textui-planner-page items 30000 25
                                    (lambda (_ i) (push i hits))) 10000))
    (should (equal hits '(10000)))
    (should (= (textui-planner-page [] -1 25 #'error) 0))))

(ert-deftest textui-planner-grid-navigation-and-region ()
  (with-temp-buffer
    (insert (textui-planner-cell "中文" 6 0)
            (textui-planner-cell "abc" 6 6) "\n"
            (textui-planner-cell "x" 6 0) "\n"
            (textui-planner-cell "y" 6 0)
            (textui-planner-cell "z" 6 6))
    (let* ((nodes (textui-planner-nodes))
           (right (textui-planner-neighbor nodes (car nodes) 'right))
           (end (textui-planner-neighbor nodes right 'down)))
      (should (= 5 (length nodes)))
      (should (eq end (car (last nodes))))
      (should (eq right (textui-planner-neighbor nodes end 'up)))
      (should-not (textui-planner-neighbor nodes end 'right))
      (should (equal (textui-planner-region nodes end right) (list right end))))))

(ert-deftest textui-planner-empty-row-is-a-target ()
  (with-temp-buffer
    (insert (textui-planner-row "one" 8) "\n" (textui-planner-row "" 8) "\n"
            (textui-planner-row "two" 8))
    (should (equal '((0 0 8 1) (0 1 8 5) (0 2 8 7)) (textui-planner-nodes)))))

(ert-deftest textui-planner-mixed-glyph-budget ()
  (let ((textui--pixel-metrics-override
         (cons (lambda (s) (* (string-width s) 12)) 10)))
    (let ((cell (textui-planner-cell "文字\nlong" 4 0)))
      (should-not (string-match-p "\n" cell))
      (should (equal (get-text-property 0 'textui-planner-cell cell) '(0 . 4)))
      (should (string-search "…" cell)))))

(provide 'textui-planner-test)
;;; textui-planner-test.el ends here
