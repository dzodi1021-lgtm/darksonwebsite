-- Wrappers installed by __install(). Forward-declared so __guard can verify
-- that the globals are either stock builtins or our own wrappers.
local __pcallW, __xpcallW, __errW, __assertW, __resumeW, __wrapCo

-- Refuse to run under an installed debug hook or wrapped debug/pcall layer.
local function __guard()
  local __dbg = __ENV.debug
  if __type(__dbg) == "table" then
    if __type(__dbg.gethook) == "function" then
      local __ok, __h = __pcall(__dbg.gethook)
      if __ok and __h ~= nil then __error("astra vm: debug hook detected") end
    end
    if __type(__dbg.getinfo) == "function" then
      local __ok, __i = __pcall(__dbg.getinfo, __type, "S")
      if not __ok or __type(__i) ~= "table" or (__i.what ~= nil and __i.what ~= "C") then
        __error("astra vm: environment hook detected")
      end
    end
    if __type(__dbg.info) == "function" then
      local __ok, __w = __pcall(__dbg.info, __type, "s")
      if not __ok or (__w ~= "[C]" and __w ~= "C") then
        __error("astra vm: environment hook detected")
      end
    end
  end
  local __p = __ENV.pcall
  if __type(__p) ~= "function" then __error("astra vm: missing runtime primitives") end
  if __p ~= __pcall and __p ~= __pcallW then
    -- Accept our own wrappers only: a Lua closure defined in this runtime
    -- chunk. Any foreign or C replacement is treated as a hook.
    local __ours = false
    if __RTSRC then
      if __type(__dbg) == "table" and __type(__dbg.info) == "function" then
        local __ok, __s = __pcall(__dbg.info, __p, "s")
        if __ok and __s == __RTSRC then __ours = true end
      elseif __type(__dbg) == "table" and __type(__dbg.getinfo) == "function" then
        local __ok, __i = __pcall(__dbg.getinfo, __p, "S")
        if __ok and __type(__i) == "table" then
          if __i.short_src ~= nil and __i.short_src == __RTSRC then
            __ours = true
          elseif __RTFULL and __i.source == __RTFULL then
            __ours = true
          end
        end
      end
    end
    if not __ours then __error("astra vm: environment hook detected") end
  end
  local __ok, __v = __pcall(function() return 1 end)
  if not __ok or __v ~= 1 then __error("astra vm: environment hook detected") end
  local __sm = getmetatable("")
  if __type(__sm) == "table" and __sm.__index ~= nil and __sm.__index ~= __ENV.string then
    __error("astra vm: environment hook detected")
  end
  -- Core primitive identity: hooks that spy on error/xpcall/assert/coroutine
  -- re-entry are refused. Only the stock captured builtins or our own wrappers
  -- are accepted.
  if __ENV.xpcall ~= nil and __ENV.xpcall ~= __xpcall and __ENV.xpcall ~= __xpcallW then
    __error("astra vm: environment hook detected")
  end
  if __ENV.error ~= __error and __ENV.error ~= __errW then
    __error("astra vm: environment hook detected")
  end
  if __ENV.assert ~= nil and __ENV.assert ~= __assert and __ENV.assert ~= __assertW then
    __error("astra vm: environment hook detected")
  end
  if __type(__coroutine) == "table" then
    if __coroutine.resume ~= __coreResume and __coroutine.resume ~= __resumeW then
      __error("astra vm: coroutine hook detected")
    end
    if __coroutine.wrap ~= nil and __coroutine.wrap ~= __coreWrap and __coroutine.wrap ~= __wrapCo then
      __error("astra vm: coroutine hook detected")
    end
  end
  -- Platform flavour selector derived from the per-build secret: each check
  -- set is exercised on its own period in addition to the full sweep.
  local __flavour = __xor16(__SA, 13457) % 4
  if __flavour == 0 and __type(__ENV.string) == "table" then
    if __type(__ENV.string.sub) ~= "function" or __type(__ENV.string.byte) ~= "function" then
      __error("astra vm: string library hook detected")
    end
    if #__ENV.string.sub("astra", 2, 4) ~= 3 then
      __error("astra vm: string library hook detected")
    end
  elseif __flavour == 1 and __type(__ENV.table) == "table" then
    local __probe = { __ENV.table.concat({ "a", "b" }, "-") }
    if #__probe ~= 1 or __probe[1] ~= "a-b" then
      __error("astra vm: table library hook detected")
    end
  elseif __flavour == 2 and __type(__ENV.math) == "table" then
    if __type(__ENV.math.floor) ~= "function" or __ENV.math.floor(3.9) ~= 3 then
      __error("astra vm: math library hook detected")
    end
  elseif __flavour == 3 and __type(__ENV.coroutine) == "table" then
    local __co = __ENV.coroutine.create(function() return __SA % 7 end)
    local __cr = __pack(__pcall(__ENV.coroutine.resume, __co))
    if not __cr[1] or not __cr[2] or __cr[3] ~= __SA % 7 then
      __error("astra vm: coroutine hook detected")
    end
  end
end

-- Shadow VM frame stacks keyed by coroutine (a sentinel stands in for the
-- main thread when coroutine.running() yields nil). Each frame is {proto, pc}
-- and is pushed on function entry / popped on RETURN; error boundaries trim
-- stale frames so a caught error never corrupts later line numbers.
local __STK = {}
local __MAINKEY = {}

do
  local __dbg = __ENV.debug
  if __type(__dbg) == "table" then
    if __type(__dbg.info) == "function" then
      local __ok, __s = __pcall(__dbg.info, 2, "s")
      if __ok and __type(__s) == "string" and __s ~= "[C]" then __RTSRC = __s end
    end
    if __type(__dbg.getinfo) == "function" then
      local __ok, __i = __pcall(__dbg.getinfo, 2, "S")
      if __ok and __type(__i) == "table" then
        if __type(__i.short_src) == "string" and __i.short_src ~= "[C]" then
          __RTSRC = __i.short_src
        end
        if __type(__i.source) == "string" then __RTFULL = __i.source end
      end
    end
  end
end

local function __cokey()
  local __c = __running()
  if __c == nil then return __MAINKEY end
  return __c
end

local function __frameLoc(__st, __idx)
  if not __st then return 1 end
  local __fr = __st[__idx or #__st]
  if not __fr then return 1 end
  local __proto = __fr[1]
  local __lines = __proto and __proto.lines
  local __pc = __fr[2] or 1
  if __lines and __lines[__pc] then return __lines[__pc] end
  return 1
end

local function __trim(__st, __depth)
  if not __st then return end
  for __i = #__st, __depth + 1, -1 do __st[__i] = nil end
end

local function __mapMsg(__err, __key, __depth)
  local __st = __STK[__key]
  local __ln = __frameLoc(__st)
  local __out = __err
  if __type(__err) == "string" then
    if __sub(__err, 1, #__SRC + 1) == __SRC .. ":" then
      __out = __err
    elseif __RTSRC and #__RTSRC > 0 and __sub(__err, 1, #__RTSRC + 1) == __RTSRC .. ":" then
      local __p = __find(__err, ": ", #__RTSRC + 2, true)
      if __p then
        __out = __SRC .. ":" .. __tostr(__ln) .. ": " .. __sub(__err, __p + 2)
      end
    end
  end
  if __depth ~= nil then __trim(__st, __depth) end
  return __out
end

__errW = function(__msg, __level)
  if __type(__msg) == "string" then
    __level = __tonum(__level) or 1
    if __level > 0 then
      local __key = __cokey()
      local __st = __STK[__key]
      local __idx = nil
      if __st then
        local __fd = #__st
        __idx = __fd - (__level - 1)
        if __idx < 1 then __idx = __fd end
      end
      local __ln = __frameLoc(__st, __idx)
      __msg = __SRC .. ":" .. __tostr(__ln) .. ": " .. __msg
    end
  end
  return __error(__msg, 0)
end

__assertW = function(__v, ...)
  if __v then return __v, ... end
  local __msg = "assertion failed!"
  if __select("#", ...) > 0 then __msg = ... end
  return __errW(__msg, 1)
end

__pcallW = function(__f, ...)
  local __key = __cokey()
  local __st = __STK[__key]
  local __d = __st and #__st or 0
  local __r = __pack(__pcall(__f, ...))
  if __r[1] then return __unpack(__r, 1, __r.n) end
  local __e = __mapMsg(__r[2], __key, __d)
  return false, __e
end

__xpcallW = function(__f, __h, ...)
  local __key = __cokey()
  local __st = __STK[__key]
  local __d = __st and #__st or 0
  local function __handler(__e)
    local __m = __mapMsg(__e, __key, __d)
    if __type(__h) == "function" then return __h(__m) end
    return __m
  end
  local __r = __pack(__xpcall(__f, __handler, ...))
  if not __r[1] and __type(__r[2]) == "string" then
    __r[2] = __mapMsg(__r[2], __key, __d)
  end
  return __unpack(__r, 1, __r.n)
end

__resumeW = function(__co, ...)
  local __st = __STK[__co]
  local __d = __st and #__st or 0
  local __r = __pack(__coreResume(__co, ...))
  if not __r[1] then
    __r[2] = __mapMsg(__r[2], __co, __d)
  end
  return __unpack(__r, 1, __r.n)
end

__wrapCo = function(__co)
  if __type(__co) == "function" then
    local __create = __coroutine.create
    if __type(__create) == "function" then __co = __create(__co) end
  end
  local function __wrapped(...)
    local __r = __pack(__resumeW(__co, ...))
    if __r[1] then return __unpack(__r, 2, __r.n) end
    return __error(__r[2], 0)
  end
  return __wrapped
end

local function __install()
  __pcall(function()
    __ENV.pcall = __pcallW
    __ENV.xpcall = __xpcallW
    __ENV.error = __errW
    __ENV.assert = __assertW
  end)
  if __type(__coroutine) == "table" then
    __pcall(function() __coroutine.resume = __resumeW end)
    __pcall(function() __coroutine.wrap = __wrapCo end)
  end
end

local function __readU(__buf, __pos)
  local __val, __shift = 0, 1
  while true do
    local __b = __buf[__pos]
    __pos = __pos + 1
    __val = __val + (__b % 128) * __shift
    if __b < 128 then break end
    __shift = __shift * 128
  end
  return __val, __pos
end

local function __readS(__buf, __pos)
  local __v, __sh = 0, 1
  while true do
    local __b = __buf[__pos]
    __pos = __pos + 1
    __v = __v + (__b % 128) * __sh
    if __b < 128 then break end
    __sh = __sh * 128
  end
  if __v % 2 == 0 then return __floor(__v / 2), __pos end
  return -__floor((__v + 1) / 2), __pos
end

-- Bitwise operators. Lua 5.4 gets native 64-bit operators through load();
-- Luau uses bit32 when present; otherwise 32-bit arithmetic emulation.
local __band, __bor, __bxor, __bnot, __shl, __shr
local __nativeBits = false
if __load then
  local __ok, __fn = __pcall(__load, "return 1 & 1")
  if __ok and __type(__fn) == "function" then
    local __ok2, __v = __pcall(__fn)
    if __ok2 and __v == 1 then
      local __ok3, __f1, __f2, __f3, __f4, __f5, __f6 = __pcall(function()
        return __load("return function(a, b) return a & b end")(),
          __load("return function(a, b) return a | b end")(),
          __load("return function(a, b) return a ~ b end")(),
          __load("return function(a) return ~a end")(),
          __load("return function(a, b) return a << b end")(),
          __load("return function(a, b) return a >> b end")()
      end)
      if __ok3 and __type(__f1) == "function" and __type(__f6) == "function" then
        __band, __bor, __bxor, __bnot, __shl, __shr = __f1, __f2, __f3, __f4, __f5, __f6
        __nativeBits = true
      end
    end
  end
end
if not __nativeBits then
  local __b32 = __ENV.bit32
  if __b32 then
    __band, __bor, __bxor, __bnot, __shl, __shr =
      __b32.band, __b32.bor, __b32.bxor, __b32.bnot, __b32.lshift, __b32.rshift
  else
    local function __u32(__x) return __floor(__x) % 4294967296 end
    local function __bitop(__x, __y, __kind)
      __x = __u32(__x)
      __y = __u32(__y)
      local __r, __p = 0, 1
      for __j = 1, 32 do
        local __xa = __x % 2
        local __xb = __y % 2
        if __kind == 0 then
          if __xa == 1 and __xb == 1 then __r = __r + __p end
        elseif __kind == 1 then
          if __xa == 1 or __xb == 1 then __r = __r + __p end
        else
          if __xa ~= __xb then __r = __r + __p end
        end
        __x = (__x - __xa) / 2
        __y = (__y - __xb) / 2
        __p = __p * 2
      end
      return __r
    end
    __band = function(__x, __y) return __bitop(__x, __y, 0) end
    __bor = function(__x, __y) return __bitop(__x, __y, 1) end
    __bxor = function(__x, __y) return __bitop(__x, __y, 2) end
    __bnot = function(__x) return 4294967295 - __u32(__x) end
    __shl = function(__x, __y)
      __x = __u32(__x)
      __y = __floor(__y)
      if __y < 0 then
        __y = -__y
        if __y >= 32 then return 0 end
        return __floor(__x / (2 ^ __y))
      end
      if __y >= 32 then return 0 end
      return (__x * (2 ^ __y)) % 4294967296
    end
    __shr = function(__x, __y)
      __x = __u32(__x)
      __y = __floor(__y)
      if __y < 0 then
        __y = -__y
        if __y >= 32 then return 0 end
        return (__x * (2 ^ __y)) % 4294967296
      end
      if __y >= 32 then return 0 end
      return __floor(__x / (2 ^ __y))
    end
  end
end
