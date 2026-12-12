# External projects corpus (generation 5)

Fourteen authentic upstream repositories that use `xmake.lua` as their own
build system. They are cloned by hand (never vendored or modified) and
pinned by commit in `corpus/external_g5.lua`; `corpus/external_runner.lua`
builds a pristine copy of each (`git archive HEAD`) twice: once with real
Xmake 3.1.3 and once with luamake, then compares the outcomes.

## Acquisition

```sh
git clone <repo> build/corpus/external-g5/<name>
git -C build/corpus/external-g5/<name> checkout <commit>
```

The runner never touches the clone; each side gets its own copy under
`build/corpus/g5/<name>/{xmake,luamake}`.

## Reproduction

```sh
lua corpus/external_runner.lua            # all 14
lua corpus/external_runner.lua --only sv  # one project
```

It writes `build/corpus/g5/results.lua` with the per-project outcome. The
current table (last run of generation 5, before the package-manager work):

| Project | Xmake | luamake | Class | luamake first error |
| --- | --- | --- | --- | --- |
| tbox | ok | fail | incompatible | `set_configvar` not supported |
| sv | ok | ok | equivalent-build | |
| fileSys | ok | ok | equivalent-build | |
| co | ok | ok | equivalent-build | |
| hn-vm-c | ok | ok | equivalent-build | |
| hn-toolkits-c | ok | ok | equivalent-build | |
| apue-xmake | ok | ok | equivalent-build | |
| ACM-Xmake-Template | ok | ok | equivalent-build | |
| template-xmake-cpp | ok | fail | incompatible | `package()` DSL (ms-proxy) collides with the Lua stdlib table |
| xmake-template | ok | fail | incompatible | `add_requires` with `configs` |
| TemplateCppProject | ok | ok | equivalent-build | |
| c-tour | ok | fail | incompatible | `add_packages` (cunit) |
| raylib-xmake-starter | ok | fail | incompatible | `add_packages` (raylib) |
| pybind11_xmake | ok | fail | incompatible | `add_packages` (pybind11) |

## Denominators

These are never mixed with the self-authored differential corpus:

- projects attempted: **14**
- buildable with real Xmake 3.1.3 here: **14**
- built with luamake: **8**
- equivalent build (both succeed): **8**
- incompatible (Xmake succeeds, luamake fails): **6**
- both fail: 0
- blocked by the environment: 0
- missing clone: 0

External compatibility is therefore **8/14 (57.1 %)** of the projects that
Xmake itself can build here. The goal for generation 5 is at least 12/14.
