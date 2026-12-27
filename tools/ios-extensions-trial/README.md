# Extensions on iPhone: a trial

Can SCANCORE run its extensions on an iPhone, with Java in a helper process
of its own and not inside the app? On computers it is done that way: the app
starts the extension host as a program of its own and the two exchange one
JSON object per line. Since iOS 26 an app may start an app extension of its
own as a separate process, so the same could work there.

This folder answers that with a small app and nothing of SCANCORE's own app.
It runs on GitHub's Mac only (`.github/workflows/ios-extensions-trial.yml`)
and is part of no release.

1. **Helper process**: the app starts its helper, exchanges lines with it, and
   survives when the helper crashes or is killed (`App/`, `Helper/`). The
   same again with the ids changed the way sideloading tools change them
   (`scripts/variant.sh`).
2. **Java in the helper**: OpenJDK's project for phones, interpreter only,
   runs a small class (`java/`).
3. **The extension host in the helper**: the host computers run, with the test
   extension and the pages of the host's own tests. Left out are the browser,
   SQLite, the JavaScript engine and the extra picture formats
   (`scripts/jars.sh`).

A simulator shows whether it works, not how fast it is on an iPhone or how
much memory the system gives a helper there.
