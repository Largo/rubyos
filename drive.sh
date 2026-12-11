#!/bin/sh
# drive.sh OUT "cmd1" "cmd2"... : boot, type commands, screendump
out=$1; shift
key() {
  case "$1" in
    ' ') k=spc;; '.') k=dot;; ',') k=comma;; '-') k=minus;; '=') k=equal;; ';') k=semicolon;; "'") k=apostrophe;;
    '/') k=slash;; '[') k=bracket_left;; ']') k=bracket_right;; '\') k=backslash;;
    '!') k=shift-1;; '@') k=shift-2;; '#') k=shift-3;; '$') k=shift-4;; '%') k=shift-5;; '^') k=shift-6;; '&') k=shift-7;;
    '*') k=shift-8;; '(') k=shift-9;; ')') k=shift-0;; '_') k=shift-minus;; '+') k=shift-equal;; ':') k=shift-semicolon;;
    '"') k=shift-apostrophe;; '?') k=shift-slash;; '<') k=shift-comma;; '>') k=shift-dot;; '|') k=shift-backslash;;
    '~') k=shift-grave_accent;; '`') k=grave_accent;; '{') k=shift-bracket_left;; '}') k=shift-bracket_right;; [A-Z]) k=shift-$(echo "$1" | tr A-Z a-z);; *) k=$1;;
  esac
  echo "sendkey $k 30"
}
{ sleep 4; for c in "$@"; do i=1; while [ $i -le ${#c} ]; do key "$(printf %s "$c" | cut -c$i)"; sleep 0.12; i=$((i+1)); done; echo "sendkey ret 30"; sleep 2; done
  echo "screendump /os/$out.ppm"; sleep 1; echo quit; } | timeout 280 qemu-system-x86_64 -m 256 -kernel /os/build/rubyos.elf -display none -vga std -serial file:/os/$out.log -monitor stdio -no-reboot -d cpu_reset,guest_errors -D /os/$out.qemu >/dev/null 2>&1
