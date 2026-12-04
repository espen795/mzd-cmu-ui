# uiterm payload

`systemApp.js.patched` is NOT in this repository: it is a modified stock file (copyright Johnson Controls / Mazda).
Build it from your own v74.00.324 dump before running `guard-install.sh`:

    sh guard/tools/make-uiterm-payload.sh <your-dump>/jci/gui/apps/system/js/systemApp.js

The script applies `systemApp-terminal.diff` and checks the md5 against `../MANIFEST.md5`.
