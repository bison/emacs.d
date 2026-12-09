;;; bison-tools.el --- Shells, environment, and external tools  -*- lexical-binding: t; -*-

;; Copyright (c) 2020-2026 Brad Ison
;; Author: Brad Ison <bison@xvdf.io>

;;; Commentary:

;; eat replaces vterm: pure elisp, so no libvterm in the images, and it
;; runs the shell on the remote side of a TRAMP connection.

;;; Code:

(require 'bison-lib)

;; The launchd plist gives the daemon a sane PATH, but GOPATH/bin and
;; the SSH/GPG sockets still only exist in a login shell.
(use-package exec-path-from-shell
  :if (or (memq window-system '(mac ns)) (daemonp))
  :custom
  (exec-path-from-shell-variables
   '("PATH" "MANPATH" "GOPATH" "SSH_AUTH_SOCK" "SSH_AGENT_PID"
     "GPG_AGENT_INFO" "LANG" "LC_CTYPE" "EMACS_SOCKET_NAME"))
  :config
  (exec-path-from-shell-initialize))

(defun bison-eshell-export-editor ()
  "Point $EDITOR and $VISUAL in this eshell at the current Emacs.
Both, because git consults $VISUAL first, so an inherited value
would silently shadow the $EDITOR export -- and `emacsclient -t'
cannot work inside eshell anyway."
  ;; `envrc--clear' kills the buffer-local `process-environment'
  ;; eshell created; without restoring it the setenv inside
  ;; `with-editor-export-editor' would leak the sleeping editor into
  ;; the global environment.
  (unless (local-variable-p 'process-environment)
    (setq-local process-environment (copy-sequence process-environment)))
  (let ((inhibit-message t))
    (with-editor-export-editor "EDITOR")
    (with-editor-export-editor "VISUAL")))

;; direnv: per-project env from .envrc, the same as the shell sees.
(use-package envrc
  :hook (emacs-startup . envrc-global-mode)
  :config
  ;; envrc-mode activates after `eshell-mode-hook' and rebuilds the
  ;; buffer-local `process-environment' -- then again on every eshell
  ;; `cd' -- discarding what `bison-eshell-export-editor' set.  The
  ;; preoutput filter with-editor installs is buffer-local and
  ;; survives, so re-exporting after each apply is enough.
  (define-advice envrc--apply (:after (buf &rest _) bison-reexport-editor)
    (with-current-buffer buf
      (when (derived-mode-p 'eshell-mode)
        (bison-eshell-export-editor)))))

(defun bison-eat-export-visual (process)
  "Export $VISUAL into eat PROCESS, as `with-editor-export-editor' does $EDITOR."
  (with-editor-export-editor "VISUAL" process))

(use-package eat
  :straight (eat :host github :repo "emacsmirror/eat")
  :bind (("C-c t" . eat-project)
         ("C-c T" . eat))
  ;; `git commit' inside eat opens in this Emacs.  with-editor handles
  ;; the process argument `eat-exec-hook' passes, and the function is
  ;; autoloaded, so this costs nothing until a terminal spawns.  $VISUAL
  ;; too, since git consults it before $EDITOR.
  :hook ((eshell-load . eat-eshell-mode)
         (eat-exec . with-editor-export-editor)
         (eat-exec . bison-eat-export-visual))
  :custom
  (eat-kill-buffer-on-exit t)
  (eat-enable-mouse t))

(defvar bison-terminal-font-family "JetBrainsMono Nerd Font Mono"
  "Font family for text in terminals: JetBrains Mono with Nerd Font icons.
The same letters as the frame's JetBrains Mono, plus icons sized to its
cells (Brewfile: font-jetbrains-mono-nerd-font).")

(defun bison-ghostel-nerd-font ()
  "Draw this terminal in `bison-terminal-font-family'.
Programs in terminals print Nerd Font icons with no font named --
Claude Code's status line, the tmux bar's powerline arrows.  Left to
Emacs's fallback they came from the proportional Symbols Nerd Font,
too wide for a cell, or for Material Design's icons past U+FFFF from
nothing.  From the terminal's own font, they sit in the grid.  Not set
for those ranges globally: a fontset entry would also beat the font
nerd-icons names, and shrink the spaces sidebar's icons with it."
  (face-remap-add-relative 'default :family bison-terminal-font-family))

(defun bison-ghostel-export-editor ()
  "Point $EDITOR and $VISUAL in the terminal about to spawn at this Emacs.
Runs from `ghostel-pre-spawn-hook', where `process-environment' is
bound to the child's environment, so with-editor's `setenv' lands
there.  Both variables, for the reason given in
`bison-eshell-export-editor'."
  (with-editor-export-editor "EDITOR")
  (with-editor-export-editor "VISUAL"))

;; ghostel: libghostty-vt in a native module.  Trial run alongside eat;
;; fetch the module once with `ghostel-download-module'.
(use-package ghostel
  :bind (("C-c v" . ghostel-project)
         ("C-c V" . ghostel))
  ;; Only reaches programs if the shell rc leaves an inherited
  ;; $EDITOR alone when $INSIDE_EMACS is set.
  :hook ((ghostel-pre-spawn . bison-ghostel-export-editor)
         (ghostel-mode . bison-ghostel-nerd-font))
  :custom
  ;; Outside straight/build/, which straight wipes on every rebuild.
  (ghostel-module-directory (bison-cache-file "ghostel/"))
  (ghostel-module-auto-install 'ask)
  ;; Not under login(1): there a closed terminal hangs up login and the
  ;; foreground job, not zsh, which then exits as if at end of input and
  ;; rewrites its whole history file -- every space's shell at once when
  ;; Emacs quits.  Started directly, zsh gets the SIGHUP and only appends.
  (ghostel-macos-login-shell nil)
  (ghostel-shell (list (or (getenv "SHELL") "/bin/zsh") "-l"))
  :config
  ;; Every mode line counts terminals whose program is working, needs
  ;; you, or has finished or failed; a click visits them in turn.
  (ghostel-status-indicator-mode 1)
  ;; M-o / M-O move between windows everywhere, terminals included;
  ;; tmux's own M-o pane cycling stays on its prefix (C-a o).
  (setopt ghostel-keymap-exceptions
          (seq-union ghostel-keymap-exceptions '("M-o" "M-O"))))

(use-package eshell
  :straight (:type built-in)
  :defer t
  :custom
  (eshell-aliases-file (expand-file-name "eshell/alias" user-emacs-directory))
  (eshell-hist-ignoredups t)
  (eshell-scroll-to-bottom-on-input 'this)
  :hook ((eshell-mode . bison-eshell-export-editor)
         (eshell-mode . (lambda () (setq-local show-trailing-whitespace nil)))))

(provide 'bison-tools)
;;; bison-tools.el ends here
