-- inject-argv.applescript <tty> <text> : text is passed as argv, so NO escaping is needed.
-- Finds the tab by EXACT tty; errors if absent. Never falls back to the front/selected tab.
on run argv
	set wantTTY to item 1 of argv
	set payload to item 2 of argv
	tell application "Terminal"
		repeat with w in windows
			repeat with t in tabs of w
				if (tty of t) is wantTTY then
					do script payload in t
					return "ok"
				end if
			end repeat
		end repeat
	end tell
	error "no tab with tty " & wantTTY
end run
