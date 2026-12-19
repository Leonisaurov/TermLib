-- termlib.size (real module): dimension resolution.
local size = require("termlib.size")
print(size.resolve(10, 80), size.resolve("50%", 80), size.resolve("auto", 80, 5))
print(size.resolve(nil, 80, 7), size.resolve({ percent = 25 }, 80), size.resolve({ cells = 200 }, 80))
print(size.resolve({ value = "10%" }, 90), size.resolve("bad%", 80, 3))
print(size.clamp(15, 10, "50%", 80), size.clamp(15, nil, 12, 80), size.clamp(15, 20, nil, 80))
print(size.is_relative("50%"), size.is_relative({ percent = 5 }), size.is_relative(10), size.is_relative("auto"))
