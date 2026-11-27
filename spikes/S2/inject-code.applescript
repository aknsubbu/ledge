-- inject-code.applescript <tty> <ascii code> : `do script (ASCII character N) in <tab>` (27 = Escape, 3 = ETX/Ctrl-C). Exact-tty match only.
on run argv
	set wantTTY to item 1 of argv
	set c to (item 2 of argv) as integer
	tell application "Terminal"
		repeat with w in windows
			repeat with t in tabs of w
				if (tty of t) is wantTTY then
					do script (ASCII character c) in t
					return "ok"
				end if
			end repeat
		end repeat
	end tell
	error "no tab with tty " & wantTTY
end run
