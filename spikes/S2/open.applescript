-- open.applescript <shell command> : `do script` WITHOUT `in` opens a NEW window; prints "windowId<TAB>tty"
on run argv
	set tb to (ASCII character 9)
	tell application "Terminal"
		set t to do script (item 1 of argv)
		set w to window 1 whose tabs contains t
		return (id of w as text) & tb & (tty of t)
	end tell
end run
