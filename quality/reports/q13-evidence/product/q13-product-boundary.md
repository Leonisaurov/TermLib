# Independent product boundary audit

- Product root: `/home/runner/work/TermLib/TermLib/quality/.work/product`
- Result: **23 checks, 23 pass, 0 fail, 5 low hardening finding(s)**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `lua.uninstall.rejects-unsafe[0]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "../outside-victim.txt"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quality |
| PASS | `lua.uninstall.rejects-unsafe[1]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "/home/runner/work/TermLib/TermLib/quality/.work/tmp/termlib-product-audit-h5dh16sw/outside-victim |
| PASS | `lua.uninstall.rejects-unsafe[2]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "sub/../../outside-victim.txt"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/ |
| PASS | `lua.uninstall.rejects-unsafe[3]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "./outside-victim.txt"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quality/ |
| PASS | `lua.uninstall.rejects-unsafe[4]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "sub\\outside-victim.txt"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quali |
| PASS | `lua.uninstall.rejects-unsafe[5]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "sub//outside-victim.txt"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quali |
| PASS | `lua.uninstall.rejects-unsafe[6]` | rc=1 out=/usr/bin/lua5.4: unsafe manifest entry in installed manifest: "sub/"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quality/.work/product/to |
| PASS | `lua.verify.accepts-good-tree` | rc=0 ok: 1 files verified |
| PASS | `lua.verify.rejects-unsafe-path` | rc=1 /usr/bin/lua5.4: malformed or unsafe manifest entry: "dc51b8c96c2d745df3bd5590d990230a482fd247123599548e0632fdbf97fc22  ../outside"
stack traceback:
	[C]: in fu |
| PASS | `lua.verify.rejects-duplicate` | rc=1 /usr/bin/lua5.4: duplicate manifest entry: ok.txt
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quality/.work/product/tools/dist.lua:411: i |
| PASS | `lua.install.rejects-unsafe-existing-manifest` | rc=1 /usr/bin/lua5.4: unsafe manifest entry in installed manifest: "../outside-victim.txt"
stack traceback:
	[C]: in function 'error'
	...ork/TermLib/TermLib/quality/.work/product/tools/dist.lua:72: in upv |
| PASS | `native.compile` | rc=0  |
| PASS | `native.install.v1` | rc=0 installed 2 files under /home/runner/work/TermLib/TermLib/quality/.work/tmp/termlib-product-audit-h5dh16sw/native-prefix
 |
| PASS | `native.upgrade.adds-removes-replaces` | rc=0 installed 2 files under /home/runner/work/TermLib/TermLib/quality/.work/tmp/termlib-product-audit-h5dh16sw/native-prefix
 |
| PASS | `native.upgrade.rollback-restores-and-cleans` | rc=1 clean_tx=True out=luamake-native-install: cannot install /home/runner/work/TermLib/TermLib/quality/.work/tmp/termlib-product-audit-h5dh16sw/native-prefix/share/blocked: Is a directory
 |
| PASS | `native.uninstall.keeps-user-file` | rc=0 out=removed 2 files from /home/runner/work/TermLib/TermLib/quality/.work/tmp/termlib-product-audit-h5dh16sw/native-prefix
 |
| PASS | `native.uninstall.rejects-unsafe[0]` | rc=1 out=luamake-native-install: unsafe manifest entry: ../native-victim.txt
luamake-native-install: unsafe or unreadable manifest under /home/runner/work/TermLib/TermLi |
| PASS | `native.uninstall.rejects-unsafe[1]` | rc=1 out=luamake-native-install: unsafe manifest entry: /home/runner/work/TermLib/TermLib/quality/.work/tmp/termlib-product-audit-h5dh16sw/native-victim.txt
luamake-nati |
| PASS | `native.uninstall.rejects-unsafe[2]` | rc=1 out=luamake-native-install: unsafe manifest entry: bin/../../native-victim.txt
luamake-native-install: unsafe or unreadable manifest under /home/runner/work/TermLib |
| PASS | `native.uninstall.rejects-unsafe[3]` | rc=1 out=luamake-native-install: unsafe manifest entry: ./native-victim.txt
luamake-native-install: unsafe or unreadable manifest under /home/runner/work/TermLib/TermLib |
| PASS | `native.uninstall.rejects-unsafe[4]` | rc=1 out=luamake-native-install: unsafe manifest entry: bin\native-victim.txt
luamake-native-install: unsafe or unreadable manifest under /home/runner/work/TermLib/TermL |
| PASS | `native.uninstall.rejects-unsafe[5]` | rc=1 out=luamake-native-install: unsafe manifest entry: bin//native-victim.txt
luamake-native-install: unsafe or unreadable manifest under /home/runner/work/TermLib/Term |
| PASS | `process.temp-and-output-bound` | rc=0 lines=5 out=PASS temp-dir-shared-0700 700
PASS jobs-outputs-correct
PASS temp-dir-removed-after-last-cleanup
PASS status-parser
PASS output-bound 120 |

## Low hardening findings (recorded, non-blocking)
- `native.manifest.trailing-slash-accepted` (low-hardening): C valid_member accepts trailing-slash member (rc=0); file remains=True; manifest removed=True; no prefix escape
- `native.manifest.embedded-nul-truncated` (low-hardening): C valid_member sees C string prefix before NUL (rc=0); file removed=True; victim intact=True; malformed entry accepted
- `lua.uninstall.symlink-directory-escape` (low-hardening): uninstall followed a symlinked directory component inside the prefix and removed a file outside the prefix; prefix is trusted-state boundary, so hardening item
- `native.install.stage-symlink-followed` (low-hardening): install removed or wrote through pre-existing .luamake-native.stage symlink into an outside directory (rc=0, victim_exists=False, wrote_outside=False)
- `native.uninstall.symlink-directory-escape` (low-hardening): uninstall followed a symlinked directory component inside the prefix and removed a file outside the prefix; prefix is trusted-state boundary, so hardening item
