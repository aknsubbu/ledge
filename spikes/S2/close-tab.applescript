-- close-tab.applescript <windowId> <tty> : closes ONLY that window, and only if its (single) tab still has that tty.
on run argv
	set wantID to (item 1 of argv) as integer
	set wantTTY to item 2 of argv
	tell application "Terminal"
		repeat with w in windows
			if (id of w) is wantID then
				if (count of tabs of w) is not 1 then error "window has more than one tab"
				if (tty of (item 1 of tabs of w)) is not wantTTY then error "tty mismatch"
				close w saving no
				return "closed"
			end if
		end repeat
	end tell
	return "window already gone"
end run
