-- luamake.sha256 (real module): digests must match the reference.
local sha = require("luamake.sha256")
print(sha.sha256(""))
print(sha.sha256("abc"))
print(sha.sha256(string.rep("a", 1000)))
print(sha.sha256("\0binary\255data"))
print(sha.hmac_sha256("key", "message"))
print(sha.hmac_sha256("", ""))
