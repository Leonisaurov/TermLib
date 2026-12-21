-- G10 external corpus: the 30 authentic repositories that the reference
-- Xmake built at least once across the G5-G9 campaigns, pinned by commit.
--
-- Every project is cloned at its pinned commit and built twice (reference
-- Xmake and luamake) under the same package environment. The list is a
-- coverage union, not a success rate: several entries are Xmake-buildable
-- while luamake still fails on them, which is exactly what G10.1 measures.
--
-- Run: MANIFEST=corpus/g10_manifest.lua SHARDS=4 sh corpus/ci_run.sh
-- or the "External corpus" workflow with manifest=corpus/g10_manifest.lua.
return {
  -- G9 campaign entries (CI-verified pins)
  { project = "tboox/benchbox", name = "benchbox", repo = "https://github.com/tboox/benchbox.git", commit = "5bdc8185009af77641f78607344afbfeb6cbc8a0" },
  { project = "fantasy-peak/frpc", name = "fantasy-peak_frpc", repo = "https://github.com/fantasy-peak/frpc.git", commit = "e7bb3007ccc9e755ae71cd22f8becfc7c3ab1079" },
  { project = "yig/GMU-CS425", name = "yig_GMU-CS425", repo = "https://github.com/yig/GMU-CS425.git", commit = "f8ab3b95f4f9bbed0f6d0291470863d8847a1b01" },
  { project = "wfrest/Json", name = "wfrest_Json", repo = "https://github.com/wfrest/Json.git", commit = "1b3af0fc386ff40985e4ca8efa650d366ada55d2" },
  { project = "AmethystAPI/Better-Inventory", name = "AmethystAPI_Better-Inventory", repo = "https://github.com/AmethystAPI/Better-Inventory.git", commit = "a433d57b9a031cb1f0ffe2aa8ae7b4614690a9ed" },
  { project = "AmelieHeinrich/Termina", name = "AmelieHeinrich_Termina", repo = "https://github.com/AmelieHeinrich/Termina.git", commit = "c3b9efec9481fd2c76e5c5d0a477859de6279ad0" },
  { project = "InfiniTensor/llaisys", name = "InfiniTensor_llaisys", repo = "https://github.com/InfiniTensor/llaisys.git", commit = "b280c2e13572c4a48a4b148e1e38359efcbdce5b" },
  { project = "Sean537/TC", name = "Sean537_TC", repo = "https://github.com/Sean537/TC.git", commit = "d134c0d45fdc0f8f4188d71bd4cda8d044013727" },
  { project = "itas109/CSerialPort", name = "itas109_CSerialPort", repo = "https://github.com/itas109/CSerialPort.git", commit = "cb8c8b4bb358c80a01f0605367a30b07643863cb" },
  { project = "lighttransport/LightUSD", name = "lighttransport_LightUSD", repo = "https://github.com/lighttransport/LightUSD.git", commit = "9223db64caaf933e5351a34f7540af292fde6237" },
  { project = "shawn666liu/ftdc2c_ctp", name = "shawn666liu_ftdc2c_ctp", repo = "https://github.com/shawn666liu/ftdc2c_ctp.git", commit = "b46a5aa0110fb0246d8f3aacf7f5689153d93daf" },
  { project = "star-hengxing/cpu_offline_renderer", name = "star-hengxing_cpu_offline_renderer", repo = "https://github.com/star-hengxing/cpu_offline_renderer.git", commit = "e82d002d8a6f1b2d64058dda32eb9cc7a28bffd1" },
  { project = "xmake-io/xmake-python", name = "xmake-io_xmake-python", repo = "https://github.com/xmake-io/xmake-python.git", commit = "3b3fa961d8e678a554e3124ebcd5141260fb1d88" },
  { project = "ziyangfu/TinyNetFlow", name = "ziyangfu_TinyNetFlow", repo = "https://github.com/ziyangfu/TinyNetFlow.git", commit = "22d3b8e291f8fe0f6f46c763502c011bea0728c5" },
  { project = "uael/sv", name = "uael_sv", repo = "https://github.com/uael/sv.git", commit = "b0c92e1be2badd67b2eb3c3baebed43b6f1962ce" },
  -- G8 expansion probe entries
  { project = "codehz/ctxco", name = "ctxco", repo = "https://github.com/codehz/ctxco.git", commit = "3653a7ae0e23fb47f1fca2ec0dcd59186d8cc94f" },
  { project = "codehz/ttp", name = "ttp", repo = "https://github.com/codehz/ttp.git", commit = "50e1ce0d8f4ce5a0f04e64a0b1010e6b31b5c7be" },
  -- G5 generation entries (host-verified pins)
  { project = "evibhm/ACM-Xmake-Template", name = "ACM-Xmake-Template", repo = "https://github.com/evibhm/ACM-Xmake-Template.git", commit = "abcb19cf300bb51bd159dbcf33a5528bb688af43" },
  { project = "Pixfri/TemplateCppProject", name = "TemplateCppProject", repo = "https://github.com/Pixfri/TemplateCppProject.git", commit = "3fafb7e6f8b9dba60f04017844e8906f58a2f49f" },
  { project = "Ca-poo/apue-xmake", name = "apue-xmake", repo = "https://github.com/Ca-poo/apue-xmake.git", commit = "56b9988b945caf617ecd9f265169c3e6272aab7b" },
  { project = "Zerounary/c-tour", name = "c-tour", repo = "https://github.com/Zerounary/c-tour.git", commit = "9998403b9607084a747a97d40d86b2bf301ae3a6" },
  { project = "idealvin/co", name = "co", repo = "https://github.com/idealvin/co.git", commit = "577e91b60f5ffe45a9236ac2f997a8375166d590" },
  { project = "zmz1998/fileSys", name = "fileSys", repo = "https://github.com/zmz1998/fileSys.git", commit = "1d119ac58be54e0f88a5428089b9bf013e5a8b8c" },
  { project = "hnchengzong/hn-toolkits-c", name = "hn-toolkits-c", repo = "https://github.com/hnchengzong/hn-toolkits-c.git", commit = "05b755b529aee532c4381d051ae43f836858d7f9" },
  { project = "hnchengzong/hn-vm-c", name = "hn-vm-c", repo = "https://github.com/hnchengzong/hn-vm-c.git", commit = "166cab893f20d020a87dcf2448ba3ea72e3ce413" },
  { project = "hh-wu/pybind11_xmake", name = "pybind11_xmake", repo = "https://github.com/hh-wu/pybind11_xmake.git", commit = "ff0ec2cc1eeee9169b1befbaca1e1a02b1bea2b1" },
  { project = "MartinElsaesser/raylib-xmake-starter", name = "raylib-xmake-starter", repo = "https://github.com/MartinElsaesser/raylib-xmake-starter.git", commit = "d82baadd6da87b7a7e5de3d13567e17329f65476" },
  { project = "tboox/tbox", name = "tbox", repo = "https://github.com/tboox/tbox.git", commit = "806854865f0200b3805be25a4cee5d6d38cc2f44" },
  { project = "kurikomoe/template-xmake-cpp", name = "template-xmake-cpp", repo = "https://github.com/kurikomoe/template-xmake-cpp.git", commit = "cc5cfb2191b3d8c73a09a4745c152d5a22c2c0e3" },
  { project = "zethcxx/xmake-template", name = "xmake-template", repo = "https://github.com/zethcxx/xmake-template.git", commit = "1a6bd929df9bf9480be77406086939b9b98d9152" },
}
