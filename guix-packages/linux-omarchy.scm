(define-module (linux-omarchy)
  #:use-module (gnu packages base)
  #:use-module (gnu packages linux)
  #:use-module (nongnu packages linux)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix git-download)
  #:use-module (guix gexp))

;; Omarchy kernel: the Arch PKGBUILD at
;;   https://github.com/omacom/omarchy-pkgs/tree/master/pkgbuilds/linux-omarchy
;; translated to Guix. Upstream kernel.org tarball + Omarchy's patch stack
;; (BORE, ADIOS, i915 PSR/FBC/panel fixes, mm/btrfs/fuse backports, ...) +
;; Omarchy's config.x86_64, i.e. what `makepkg` does in prepare().
;;
;; Deliberately not carried over from the PKGBUILD:
;;  - the linux-omarchy-nvidia-open subpackage (mahakala is Intel-only);
;;  - Rust: Guix's kernel build has no rustc/bindgen, so CONFIG_RUST is unset
;;    explicitly (Omarchy uses it only for drivers this laptop lacks, e.g. nova).
;;
;; To upgrade: bump %omarchy-pkgs-commit and %omarchy-version to the values in
;; that commit's PKGBUILD, then refresh both hashes (`guix hash -rx` on a
;; checkout of the commit; `guix download` for the kernel tarball).

(define %omarchy-pkgs-commit "382d2c495f1c0a3ca6684c9b09ea2c10d78d6f22")
(define %omarchy-pkgs-hash "1a4zq3d3544xc58xbdy87flkbkvqy4c3bm8hdjgvp7mc6bsxdcm5")
(define %omarchy-version "7.3.6")       ;pkgver in the pinned PKGBUILD
(define %kernel-hash "08spsh8mx1xvc080y2ihs3gqkx91yh551kfnjbxay3valxsx90w1")

(define %omarchy-pkgs
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/omacom/omarchy-pkgs")
          (commit %omarchy-pkgs-commit)))
    (file-name (git-file-name "omarchy-pkgs" (string-take %omarchy-pkgs-commit 7)))
    (sha256 (base32 %omarchy-pkgs-hash))))

(define %omarchy-dir "/pkgbuilds/linux-omarchy")

;; makepkg applies the patches in source=() order with `patch -Np1 --fuzz=0`.
;; In the pinned PKGBUILD that order is exactly the sorted *.patch file names,
;; so apply the sorted directory listing. prepare() skips the ipu7-*, nvidia-*
;; and nvidia580-* patches, because they patch out-of-tree modules. Skip the
;; same three prefixes here. A new patch with a new prefix then fails loudly.
(define %omarchy-source
  (origin
    (method url-fetch)
    (uri (string-append "https://cdn.kernel.org/pub/linux/kernel/v"
                        (car (string-split %omarchy-version #\.))
                        ".x/linux-" %omarchy-version ".tar.xz"))
    (sha256 (base32 %kernel-hash))
    (modules '((guix build utils)))
    (snippet
     #~(for-each
        (lambda (p)
          (format #t "Applying patch ~a...~%" (basename p))
          (invoke #+(file-append patch "/bin/patch") "-Np1" "--fuzz=0" "-i" p))
        (sort (filter
               (lambda (p)
                 (let ((name (basename p)))
                   (not (or (string-prefix? "ipu7-" name)
                            (string-prefix? "nvidia-" name)
                            (string-prefix? "nvidia580-" name)))))
               (find-files #$(file-append %omarchy-pkgs %omarchy-dir)
                           "\\.patch$"))
              string<?)))))

;; Omarchy's config.x86_64 is a full .config, and Guix's verify-config phase
;; requires every line of the defconfig to survive `make`. Drop the lines Kconfig
;; recomputes from the toolchain (Omarchy builds with a newer GCC, plus rustc,
;; bindgen) and the Rust-only drivers that vanish once CONFIG_RUST is unset.
(define %omarchy-defconfig
  (computed-file
   "omarchy-defconfig"
   #~(begin
       (use-modules (ice-9 rdelim) (ice-9 regex))
       (define toolchain-derived
         (make-regexp
          (string-append
           "^(# )?CONFIG_(CC_VERSION_TEXT|[A-Z]+_VERSION(_TEXT)?|CC_HAS_[A-Z0-9_]+"
           "|RUSTC?_[A-Z0-9_]+|BINDGEN_[A-Z0-9_]+|DRM_PANIC_SCREEN_QR_[A-Z_]+"
           "|ANDROID_BINDER_IPC_RUST|ANDROID_BINDER_DEVICES)[= ]")))
       (call-with-output-file #$output
         (lambda (out)
           (call-with-input-file
               #$(file-append %omarchy-pkgs %omarchy-dir "/config.x86_64")
             (lambda (in)
               (let loop ((line (read-line in)))
                 (unless (eof-object? line)
                   (unless (regexp-exec toolchain-derived line)
                     (write-line line out))
                   (loop (read-line in)))))))))))

(define-public linux-omarchy
  (let ((base (customize-linux
               #:name "linux-omarchy"
               #:linux linux
               #:source %omarchy-source
               #:defconfig %omarchy-defconfig
               #:configs '("CONFIG_LOCALVERSION=\"-omarchy\""
                           "# CONFIG_RUST is not set"))))
    (package
      (inherit base)
      (version %omarchy-version))))
