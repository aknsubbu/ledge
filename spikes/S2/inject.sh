#!/bin/bash
# inject.sh <argv|literal> <tty> <textfile>
#  argv    : text goes in as an osascript argument (no escaping)
#  literal : builds AppleScript SOURCE with the text as a string literal, escaping `\` -> `\\` then `"` -> `\"`
#            (this is what Swift NSAppleScript(source:) has to do; it is the rule Ledge ships)
# Hard guards: refuses any tty recorded in out/preexisting-ttys.txt; tab located by exact tty only.
source "$(dirname "$0")/lib.sh"
mode="$1"; tty="$2"; file="$3"
if grep -qxF "$tty" "$OUT/preexisting-ttys.txt"; then echo "REFUSED: $tty is a pre-existing tab" >&2; exit 3; fi
[ -n "$S2_TTY" ] && [ "$tty" != "$S2_TTY" ] && { echo "REFUSED: tty != S2_TTY" >&2; exit 3; }
case "$mode" in
  esc)  to 15 osascript "$S2/inject-code.applescript" "$tty" 27 ;;
  ctrlc) to 15 osascript "$S2/inject-code.applescript" "$tty" 3 ;;
  argv) text="$(cat "$file"; printf x)"; text="${text%x}"
        to 15 osascript "$S2/inject-argv.applescript" "$tty" "$text" ;;
  literal) src="$OUT/.inject-literal.applescript"
        TTY="$tty" perl -0777 -e '
          open F, "<:raw", $ARGV[0]; local $/; my $t = <F>; close F;
          $t =~ s/\\/\\\\/g; $t =~ s/"/\\"/g;
          print "tell application \"Terminal\"\n repeat with w in windows\n  repeat with t in tabs of w\n   if (tty of t) is \"$ENV{TTY}\" then\n    do script \"$t\" in t\n    return \"ok\"\n   end if\n  end repeat\n end repeat\nend tell\nerror \"no tab with tty $ENV{TTY}\"\n";
        ' "$file" > "$src"
        to 15 osascript "$src" ;;
esac
