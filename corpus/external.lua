-- External open-source projects used by the differential corpus.
-- Revisions are pinned; the corpus clones them into build/corpus/external/.
-- Only local builds are performed (no redistribution).
return {
  {
    name = "ltui",
    dir = "build/corpus/external/ltui",
    repo = "https://github.com/tboox/ltui",
    commit = "6933a4363b77f5be73a0425e634cfd4ba81fbfaa",
    license = "Apache-2.0",
  },
  {
    name = "luject",
    dir = "build/corpus/external/luject",
    repo = "https://github.com/hack0z/luject",
    commit = "8e136f3f8538af420935eb9353844751e12109a7",
    license = "Apache-2.0",
  },
  {
    name = "xmake-cpputest",
    dir = "build/corpus/external/xmake-cpputest",
    repo = "https://github.com/longbai/xmake-cpputest",
    commit = "c32f9d00c25830bfa4ccd61d8e20f3e15412d540",
    license = "not specified in the repository",
  },
  {
    name = "quickjs-xmake",
    dir = "build/corpus/external/quickjs-xmake",
    repo = "https://github.com/moheng233/quickjs-xmake",
    commit = "ba12ef248f86f45bcc8a4e346d9b5c3216dea5ab",
    license = "not specified in the repository",
  },
  {
    name = "lua-runtime",
    dir = "build/corpus/external/lua-runtime",
    repo = "https://github.com/MaxwellGengYF/lua-runtime",
    commit = "62372dfacb8d223c532ff1e4d4602c271ac01e95",
    license = "MIT",
  },
}
