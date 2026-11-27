// read-tab.js <tty> [history] : visible contents (or full history) of the tab with that exact tty. Read-only.
function run(argv) {
  var T = Application('Terminal');
  var ws = T.windows();
  for (var i = 0; i < ws.length; i++) {
    var ts = ws[i].tabs();
    for (var j = 0; j < ts.length; j++) {
      if (ts[j].tty() === argv[0]) return argv[1] === 'history' ? ts[j].history() : ts[j].contents();
    }
  }
  throw new Error('no tab with tty ' + argv[0]);
}
