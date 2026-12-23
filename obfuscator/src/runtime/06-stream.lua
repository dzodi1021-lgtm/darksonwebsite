-- Dual 16-bit LCG stream cipher with byte-substitution feedback. Must mirror
-- cipherBytes() in encode.mjs: cipher[i] = S(plain[i] ^ k ^ cipher[i-1]).
local function __cipher(__bytes, __n, __sa, __sb)
  local __a = __sa % 65536
  local __b = __sb % 65536
  local __out = {}
  local __prev = 0
  for __i = 1, __n do
    __a = (__a * __A1 + __C1) % 65536
    __b = (__b * __A2 + __C2) % 65536
    local __k = __xor8(__floor(__a / 256), __floor(__b / 256))
    local __c = __bytes[__i]
    __out[__i] = __xor8(__xor8(__ISB[__c], __k), __prev)
    __prev = __c
  end
  return __out
end
