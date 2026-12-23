-- 8-bit XOR lookup table, built arithmetically so it parses on Luau.
local __XLO = {}
for __xa = 0, 15 do
  local __row = {}
  for __xb = 0, 15 do
    local __r, __p, __x, __y = 0, 1, __xa, __xb
    for __i = 1, 4 do
      if __x % 2 ~= __y % 2 then __r = __r + __p end
      __x = __floor(__x / 2)
      __y = __floor(__y / 2)
      __p = __p * 2
    end
    __row[__xb] = __r
  end
  __XLO[__xa] = __row
end

local function __xor8(__a, __b)
  return __XLO[__a % 16][__b % 16] + 16 * __XLO[__floor(__a / 16)][__floor(__b / 16)]
end

local function __xor16(__x, __y)
  return __xor8(__floor(__x / 256), __floor(__y / 256)) * 256 + __xor8(__x % 256, __y % 256)
end
