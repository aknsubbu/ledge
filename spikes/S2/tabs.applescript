-- lists every Terminal tab: windowId<TAB>tty<TAB>busy   (read-only; never writes to a tab)
set tb to (ASCII character 9)
tell application "Terminal"
	set out to ""
	repeat with w in windows
		repeat with t in tabs of w
			set out to out & (id of w) & tb & (tty of t) & tb & (busy of t) & linefeed
		end repeat
	end repeat
	return out
end tell
