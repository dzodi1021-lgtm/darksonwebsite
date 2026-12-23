-- Adler-32 over decoded payload bytes — mirrors adler32() in encode.mjs.
local function __adler(__buf, __n)
  local __s1, __s2 = 1, 0
  for __i = 1, __n do
    __s1 = (__s1 + __buf[__i]) % 65521
    __s2 = (__s2 + __s1) % 65521
  end
  return __s2 * 65536 + __s1
end
