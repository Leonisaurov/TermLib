package.path = '/workspace/TermLib/compiler/src/?.lua;' .. package.path
local dir = '/tmp/luanc-cache-corruption-proof'
os.execute('rm -rf ' .. dir .. ' && mkdir -p ' .. dir)
local c = require('luanc.cache')
local key = c.key({'same-size-corruption-probe'})
local out = dir .. '/out'
local f = assert(io.open(out, 'wb')); f:write('\127ELF' .. string.rep('A', 124)); f:close()
assert(c.store(key, out))
local path = assert(c.fetch(key, 'exe'))
local data = assert(io.open(path, 'rb')):read('*a')
local changed = data:sub(1, 40) .. 'Z' .. data:sub(42)
local g = assert(io.open(path, 'wb')); g:write(changed); g:close()
local hit = c.fetch(key, 'exe')
print('same_size=' .. tostring(#data == #changed))
print('elf_magic_preserved=' .. tostring(changed:sub(1,4) == '\127ELF'))
print('cache_fetch_returns_hit=' .. tostring(hit ~= nil))
