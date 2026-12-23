-- Rebuild the eight 16-bit build secrets from their three shares:
-- (ia, ib) seed proto streams, (sa, sb) the outer stream, (a1,c1,a2,c2) are
-- the per-build LCG parameters. Must mirror keyShares() in encode.mjs.
local function __key(__i)
  local __o = __i * 3
  local __s1, __s2, __s3 = __KD[__o + 1], __KD[__o + 2], __KD[__o + 3]
  return __xor16((__s1 + __s2 * 40503) % 65536, __s3)
end
local __IA, __IB, __SA, __SB = __key(0), __key(1), __key(2), __key(3)
local __A1, __C1, __A2, __C2 = __key(4), __key(5), __key(6), __key(7)
local __SCA, __SCC, __SCS = __key(8), __key(9), __key(10)
