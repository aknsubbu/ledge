// front.js            -> prints frontmost app JSON (no Automation consent needed: pure AppKit)
// front.js restore PID -> activates that pid
ObjC.import('AppKit');
function run(argv) {
  if (argv[0] === 'restore') {
    var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(parseInt(argv[1], 10));
    if (!app || app.isNil()) return 'no-such-pid';
    app.activateWithOptions(2); // NSApplicationActivateIgnoringOtherApps
    return 'restored';
  }
  var f = $.NSWorkspace.sharedWorkspace.frontmostApplication;
  return JSON.stringify({bundle: ObjC.unwrap(f.bundleIdentifier), name: ObjC.unwrap(f.localizedName), pid: f.processIdentifier});
}
