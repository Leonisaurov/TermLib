-- Generation-5 external project corpus (pinned, local builds only).
--
-- These are authentic upstream repositories that use xmake.lua as their own
-- build system. They are cloned by hand (never vendored or modified) into
-- build/corpus/external-g5/<name> and pinned by commit; see
-- docs/external-projects.md for the acquisition commands and for the full
-- result table. corpus/external_runner.lua builds a pristine copy of each
-- with real Xmake and with luamake and compares the outcomes.
return {
  { name = "tbox", repo = "https://github.com/tboox/tbox",
    commit = "806854865f0200b3805be25a4cee5d6d38cc2f44", license = "Apache-2.0" },
  { name = "sv", repo = "https://github.com/uael/sv",
    commit = "b0c92e1be2badd67b2eb3c3baebed43b6f1962ce", license = "Unlicense" },
  { name = "fileSys", repo = "https://github.com/zmz1998/fileSys",
    commit = "1d119ac58be54e0f88a5428089b9bf013e5a8b8c", license = "GPL-3.0" },
  { name = "co", repo = "https://github.com/idealvin/co",
    commit = "577e91b60f5ffe45a9236ac2f997a8375166d590", license = "MIT" },
  { name = "hn-vm-c", repo = "https://github.com/hnchengzong/hn-vm-c",
    commit = "166cab893f20d020a87dcf2448ba3ea72e3ce413", license = "MIT" },
  { name = "hn-toolkits-c", repo = "https://github.com/hnchengzong/hn-toolkits-c",
    commit = "05b755b529aee532c4381d051ae43f836858d7f9", license = "MIT" },
  { name = "apue-xmake", repo = "https://github.com/Ca-poo/apue-xmake",
    commit = "56b9988b945caf617ecd9f265169c3e6272aab7b", license = "GPL-3.0" },
  { name = "ACM-Xmake-Template", repo = "https://github.com/evibhm/ACM-Xmake-Template",
    commit = "abcb19cf300bb51bd159dbcf33a5528bb688af43", license = "not specified" },
  { name = "template-xmake-cpp", repo = "https://github.com/kurikomoe/template-xmake-cpp",
    commit = "cc5cfb2191b3d8c73a09a4745c152d5a22c2c0e3", license = "not specified" },
  { name = "xmake-template", repo = "https://github.com/zethcxx/xmake-template",
    commit = "1a6bd929df9bf9480be77406086939b9b98d9152", license = "MIT" },
  { name = "TemplateCppProject", repo = "https://github.com/Pixfri/TemplateCppProject",
    commit = "3fafb7e6f8b9dba60f04017844e8906f58a2f49f", license = "MIT" },
  { name = "c-tour", repo = "https://github.com/Zerounary/c-tour",
    commit = "9998403b9607084a747a97d40d86b2bf301ae3a6", license = "not specified" },
  { name = "raylib-xmake-starter", repo = "https://github.com/MartinElsaesser/raylib-xmake-starter",
    commit = "d82baadd6da87b7a7e5de3d13567e17329f65476", license = "not specified" },
  { name = "pybind11_xmake", repo = "https://github.com/hh-wu/pybind11_xmake",
    commit = "ff0ec2cc1eeee9169b1befbaca1e1a02b1bea2b1", license = "not specified" },
}
