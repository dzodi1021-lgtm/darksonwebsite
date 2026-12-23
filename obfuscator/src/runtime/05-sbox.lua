-- Per-build byte substitution box and its inverse. Mirror makeSbox() in
-- encode.mjs; the encoder applies S, the runtime applies S^-1.
local __ISB = {}
do
  local __s = {}
  for __i = 0, 255 do __s[__i] = __i end
  local __x = __SCS % 65536
  for __i = 255, 1, -1 do
    __x = (__x * __SCA + __SCC) % 65536
    local __j = __x % (__i + 1)
    __s[__i], __s[__j] = __s[__j], __s[__i]
  end
  for __i = 0, 255 do __ISB[__s[__i]] = __i end
end
