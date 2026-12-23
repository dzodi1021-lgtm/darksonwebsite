-- Flat interpreter: protos whose locals are never captured by a child closure
-- keep plain values in R, with no per-register cell tables. Hottest opcodes
-- are checked first because the dispatch is a linear elseif chain.
__execFlat = function(__proto, __upvals, __R, __va, __van)
  local __code = __proto.code
  local __K = __proto.k
  local __ncode = #__code
  local __cok = __cokey()
  local __st = __STK[__cok]
  if not __st then __st = {}; __STK[__cok] = __st end
  local __fi = #__st + 1
  local __fr = { __proto, 1 }
  __st[__fi] = __fr
  local __pc = __proto.entry
  if not __pc then __error("astra vm: bad proto") end
  local __openTop = 0
  local __gd = 0

  while __pc <= __ncode do
    local __ins = __code[__pc]
    __fr[2] = __pc
    __pc = __pc + 1
    local __op = __ins[1]

    if __op > 4095 then
      local __sk = __SUP[__op]
      if __sk == 0 then
        local __a = __ins[2]
        local __o = __ENV[__K[__ins[3] + 1]]
        __R[__a] = __o
        __R[__a] = __o[__K[__ins[4] + 1]]
      elseif __sk == 1 then
        local __a = __ins[2]
        local __o = __upvals[__ins[3] + 1][1]
        __R[__a] = __o
        __R[__a] = __o[__K[__ins[4] + 1]]
      elseif __sk == 2 then
        __R[__ins[2]] = {}
        __R[__ins[3]] = __K[__ins[4] + 1]
      elseif __sk == 3 then
        local __pack = __ins[3]
        local __val = __K[__ins[4] + 1]
        __R[__pack % 1024] = __val
        __R[__ins[2]][__floor(__pack / 1024)] = __val
      elseif __sk == 4 then
        local __a = __ins[2]
        local __o = __R[__a]
        local __m = __o[__K[__ins[3] + 1]]
        __R[__a] = __m
        __R[__a + 1] = __o
        if __ins[4] == 0 then __m(__o) else __R[__a] = __m(__o) end
      else
        __error("astra vm: bad superopcode")
      end

    elseif __op == __FORLOOP then
      local __fb = __ins[3]
      local __cur = __R[__fb] + __R[__fb + 2]
      local __limit = __R[__fb + 1]
      local __step = __R[__fb + 2]
      if (__step > 0 and __cur <= __limit) or (__step < 0 and __cur >= __limit) then
        __R[__fb] = __cur
        __R[__fb + 3] = __cur
        __pc = __pc + __ins[2]
        __gd = __gd + 1
        if __gd >= __GP then __gd = 0; __guard() end
      end

    elseif __op == __MULK then
      __R[__ins[2]] = __R[__ins[3]] * __K[__ins[4] + 1]

    elseif __op == __ADD then
      __R[__ins[2]] = __R[__ins[3]] + __R[__ins[4]]

    elseif __op == __MODK then
      __R[__ins[2]] = __R[__ins[3]] % __K[__ins[4] + 1]

    elseif __op == __CALLU then
      local __a, __pk = __ins[2], __ins[4]
      local __f = __upvals[__ins[3] + 1][1]
      if __pk == 514 then
        -- One argument, one result: the recursive-call shape.
        __R[__a] = __f(__R[__a + 1])
      else
      local __argc = __pk % 256 - 1
      local __nres = __floor(__pk / 256) - 1
      local __nargs
      if __argc < 0 then
        __nargs = __openTop - (__a + 1)
        if __nargs < 0 then __nargs = 0 end
      else
        __nargs = __argc
      end
      if __nres == 1 then
        if __nargs == 0 then
          __R[__a] = __f()
        elseif __nargs == 1 then
          __R[__a] = __f(__R[__a + 1])
        elseif __nargs == 2 then
          __R[__a] = __f(__R[__a + 1], __R[__a + 2])
        elseif __nargs == 3 then
          __R[__a] = __f(__R[__a + 1], __R[__a + 2], __R[__a + 3])
        else
          local __av = {}
          for __i = 1, __nargs do __av[__i] = __R[__a + __i] end
          __R[__a] = __f(__unpack(__av, 1, __nargs))
        end
      elseif __nres == 0 then
        if __nargs == 0 then
          __f()
        elseif __nargs == 1 then
          __f(__R[__a + 1])
        elseif __nargs == 2 then
          __f(__R[__a + 1], __R[__a + 2])
        elseif __nargs == 3 then
          __f(__R[__a + 1], __R[__a + 2], __R[__a + 3])
        else
          local __av = {}
          for __i = 1, __nargs do __av[__i] = __R[__a + __i] end
          __f(__unpack(__av, 1, __nargs))
        end
      else
        local __res
        if __nargs == 0 then
          __res = __pack(__f())
        elseif __nargs == 1 then
          __res = __pack(__f(__R[__a + 1]))
        elseif __nargs == 2 then
          __res = __pack(__f(__R[__a + 1], __R[__a + 2]))
        elseif __nargs == 3 then
          __res = __pack(__f(__R[__a + 1], __R[__a + 2], __R[__a + 3]))
        else
          local __av = {}
          for __i = 1, __nargs do __av[__i] = __R[__a + __i] end
          __res = __pack(__f(__unpack(__av, 1, __nargs)))
        end
        if __nres < 0 then
          local __rn = __res.n
          for __i = 1, __rn do
            __R[__a + __i - 1] = __res[__i]
          end
          __openTop = __a + __rn
        else
          for __i = 1, __nres do
            __R[__a + __i - 1] = __res[__i]
          end
        end
      end
      end

    elseif __op == __CALL then
      local __a, __argc, __nres = __ins[2], __ins[3], __ins[4]
      local __f = __R[__a]
      local __nargs
      if __argc < 0 then
        __nargs = __openTop - (__a + 1)
        if __nargs < 0 then __nargs = 0 end
      else
        __nargs = __argc
      end
      if __nres == 1 then
        if __nargs == 0 then
          __R[__a] = __f()
        elseif __nargs == 1 then
          __R[__a] = __f(__R[__a + 1])
        elseif __nargs == 2 then
          __R[__a] = __f(__R[__a + 1], __R[__a + 2])
        elseif __nargs == 3 then
          __R[__a] = __f(__R[__a + 1], __R[__a + 2], __R[__a + 3])
        else
          local __av = {}
          for __i = 1, __nargs do __av[__i] = __R[__a + __i] end
          __R[__a] = __f(__unpack(__av, 1, __nargs))
        end
      elseif __nres == 0 then
        if __nargs == 0 then
          __f()
        elseif __nargs == 1 then
          __f(__R[__a + 1])
        elseif __nargs == 2 then
          __f(__R[__a + 1], __R[__a + 2])
        elseif __nargs == 3 then
          __f(__R[__a + 1], __R[__a + 2], __R[__a + 3])
        else
          local __av = {}
          for __i = 1, __nargs do __av[__i] = __R[__a + __i] end
          __f(__unpack(__av, 1, __nargs))
        end
      else
        local __res
        if __nargs == 0 then
          __res = __pack(__f())
        elseif __nargs == 1 then
          __res = __pack(__f(__R[__a + 1]))
        elseif __nargs == 2 then
          __res = __pack(__f(__R[__a + 1], __R[__a + 2]))
        elseif __nargs == 3 then
          __res = __pack(__f(__R[__a + 1], __R[__a + 2], __R[__a + 3]))
        else
          local __av = {}
          for __i = 1, __nargs do __av[__i] = __R[__a + __i] end
          __res = __pack(__f(__unpack(__av, 1, __nargs)))
        end
        if __nres < 0 then
          local __rn = __res.n
          for __i = 1, __rn do
            __R[__a + __i - 1] = __res[__i]
          end
          __openTop = __a + __rn
        else
          for __i = 1, __nres do
            __R[__a + __i - 1] = __res[__i]
          end
        end
      end

    elseif __op == __RETURN then
      local __a, __nret = __ins[2], __ins[3]
      if __nret < 0 then __nret = __openTop - __a end
      __st[__fi] = nil
      if __nret <= 0 then return end
      if __nret == 1 then return __R[__a] end
      local __out = {}
      for __i = 0, __nret - 1 do __out[__i + 1] = __R[__a + __i] end
      return __unpack(__out, 1, __nret)

    elseif __op == __SUBK then
      __R[__ins[2]] = __R[__ins[3]] - __K[__ins[4] + 1]

    elseif __op == __GETTABLE then
      __R[__ins[2]] = __R[__ins[3]][__R[__ins[4]]]

    elseif __op == __SETTABLE then
      local __a, __b, __c = __ins[2], __ins[3], __ins[4]
      __R[__a][__R[__b]] = __R[__c]

    elseif __op == __JMPF then
      if not __R[__ins[3]] then __pc = __pc + __ins[2] end

    elseif __op == __GETUPVAL then
      __R[__ins[2]] = __upvals[__ins[3] + 1][1]

    elseif __op == __CONCAT then
      __R[__ins[2]] = __R[__ins[3]] .. __R[__ins[4]]

    elseif __op == __GETGLOBAL then
      __R[__ins[2]] = __ENV[__K[__ins[3] + 1]]

    elseif __op == __LTK then
      __R[__ins[2]] = __R[__ins[3]] < __K[__ins[4] + 1]

    elseif __op == __JMP then
      local __d = __ins[2]
      __pc = __pc + __d
      if __d < 0 then
        __gd = __gd + 1
        if __gd >= __GP then __gd = 0; __guard() end
      end

    elseif __op == __MOVE then
      __R[__ins[2]] = __R[__ins[3]]

    elseif __op == __LOADK then
      __R[__ins[2]] = __K[__ins[3] + 1]

    elseif __op == __SUB then
      __R[__ins[2]] = __R[__ins[3]] - __R[__ins[4]]

    elseif __op == __LT then
      __R[__ins[2]] = __R[__ins[3]] < __R[__ins[4]]

    elseif __op == __LE then
      __R[__ins[2]] = __R[__ins[3]] <= __R[__ins[4]]

    elseif __op == __EQ then
      __R[__ins[2]] = __R[__ins[3]] == __R[__ins[4]]

    elseif __op == __NE then
      __R[__ins[2]] = __R[__ins[3]] ~= __R[__ins[4]]

    elseif __op == __GT then
      __R[__ins[2]] = __R[__ins[3]] > __R[__ins[4]]

    elseif __op == __GE then
      __R[__ins[2]] = __R[__ins[3]] >= __R[__ins[4]]

    elseif __op == __JMPT then
      if __R[__ins[3]] then __pc = __pc + __ins[2] end

    elseif __op == __JMPNIL then
      if __R[__ins[3]] == nil then __pc = __pc + __ins[2] end

    elseif __op == __FORPREP then
      local __fb = __ins[3]
      local __init = __R[__fb]
      local __limit = __R[__fb + 1]
      local __step = __R[__fb + 2]
      if __step == 0 then error("'for' step is zero") end
      if (__step > 0 and __init > __limit) or (__step < 0 and __init < __limit) then
        __pc = __pc + __ins[2]
      else
        __R[__fb + 3] = __init
      end

    elseif __op == __GETFIELD then
      __R[__ins[2]] = __R[__ins[3]][__K[__ins[4] + 1]]

    elseif __op == __SETFIELD then
      local __a, __b, __c = __ins[2], __ins[3], __ins[4]
      __R[__b][__K[__c + 1]] = __R[__a]

    elseif __op == __SELF then
      local __a, __b, __c = __ins[2], __ins[3], __ins[4]
      local __o = __R[__a]
      __R[__a] = __o[__K[__c + 1]]
      __R[__b] = __o

    elseif __op == __NEWTABLE then
      __R[__ins[2]] = {}

    elseif __op == __APPEND1 then
      local __t = __R[__ins[2]]
      __t[#__t + 1] = __R[__ins[3]]

    elseif __op == __APPENDMULTI then
      local __t = __R[__ins[2]]
      local __ab = __ins[3]
      local __idx = __ins[4] + 1
      for __i = __ab, __openTop - 1 do
        __t[__idx] = __R[__i]
        __idx = __idx + 1
      end

    elseif __op == __SETINT then
      __R[__ins[2]][__ins[3]] = __R[__ins[4]]

    elseif __op == __LOADNIL then
      local __a, __n = __ins[2], __ins[3]
      if __n == 1 then
        __R[__a] = nil
      else
        for __i = 0, __n - 1 do __R[__a + __i] = nil end
      end

    elseif __op == __LOADBOOL then
      __R[__ins[2]] = __ins[3] ~= 0

    elseif __op == __VARARG then
      local __a, __n = __ins[2], __ins[3]
      if __n < 0 then
        if __va then
          for __i = 1, __van do __R[__a + __i - 1] = __va[__i] end
        end
        __openTop = __a + __van
      else
        for __i = 0, __n - 1 do
          __R[__a + __i] = __va and __va[__i + 1]
        end
      end

    elseif __op == __SETGLOBAL then
      __ENV[__K[__ins[3] + 1]] = __R[__ins[2]]

    elseif __op == __SETUPVAL then
      __upvals[__ins[3] + 1][1] = __R[__ins[2]]

    elseif __op == __LEN then
      __R[__ins[2]] = #__R[__ins[3]]

    elseif __op == __IDIV then
      local __x, __y = __R[__ins[3]], __R[__ins[4]]
      if __y == 0 then error("attempt to divide by zero") end
      __R[__ins[2]] = __floor(__x / __y)

    elseif __op == __DIV then
      __R[__ins[2]] = __R[__ins[3]] / __R[__ins[4]]

    elseif __op == __MOD then
      __R[__ins[2]] = __R[__ins[3]] % __R[__ins[4]]

    elseif __op == __POW then
      __R[__ins[2]] = __R[__ins[3]] ^ __R[__ins[4]]

    elseif __op == __DIVK then
      __R[__ins[2]] = __R[__ins[3]] / __K[__ins[4] + 1]

    elseif __op == __IDIVK then
      local __y = __K[__ins[4] + 1]
      if __y == 0 then error("attempt to divide by zero") end
      __R[__ins[2]] = __floor(__R[__ins[3]] / __y)

    elseif __op == __POWK then
      __R[__ins[2]] = __R[__ins[3]] ^ __K[__ins[4] + 1]

    elseif __op == __EQK then
      __R[__ins[2]] = __R[__ins[3]] == __K[__ins[4] + 1]

    elseif __op == __NEK then
      __R[__ins[2]] = __R[__ins[3]] ~= __K[__ins[4] + 1]

    elseif __op == __LEK then
      __R[__ins[2]] = __R[__ins[3]] <= __K[__ins[4] + 1]

    elseif __op == __GTK then
      __R[__ins[2]] = __R[__ins[3]] > __K[__ins[4] + 1]

    elseif __op == __GEK then
      __R[__ins[2]] = __R[__ins[3]] >= __K[__ins[4] + 1]

    elseif __op == __UNM then
      __R[__ins[2]] = -__R[__ins[3]]

    elseif __op == __NOT then
      __R[__ins[2]] = not __R[__ins[3]]

    elseif __op == __MUL then
      __R[__ins[2]] = __R[__ins[3]] * __R[__ins[4]]

    elseif __op == __BNOT then
      __R[__ins[2]] = __bnot(__R[__ins[3]])

    elseif __op == __BAND then
      __R[__ins[2]] = __band(__R[__ins[3]], __R[__ins[4]])

    elseif __op == __BOR then
      __R[__ins[2]] = __bor(__R[__ins[3]], __R[__ins[4]])

    elseif __op == __BXOR then
      __R[__ins[2]] = __bxor(__R[__ins[3]], __R[__ins[4]])

    elseif __op == __SHL then
      __R[__ins[2]] = __shl(__R[__ins[3]], __R[__ins[4]])

    elseif __op == __SHR then
      __R[__ins[2]] = __shr(__R[__ins[3]], __R[__ins[4]])

    elseif __op == __CLOSURE then
      local __child = __loadProto(__ins[3] + 1)
      local __ups = __child.upvals
      local __cells = {}
      for __i = 1, #__ups do
        __cells[__i] = __upvals[__ups[__i][2] + 1]
      end
      __R[__ins[2]] = __make(__child, __cells)

    elseif __op == __CLOSE then
      __openTop = __openTop

    elseif __op == __FORCALL then
      local __fb, __fn = __ins[2], __ins[3]
      local __f = __R[__fb]
      local __res
      if __type(__f) == "table" then
        local __mt = getmetatable(__f)
        local __it = __mt and __mt.__iter
        if __it ~= nil then
          local __ia, __ib, __ic = __it(__f)
          if __type(__ia) == "function" then
            __R[__fb] = __ia
            __R[__fb + 1] = __ib
            __R[__fb + 2] = __ic
          end
          __res = __pack(__ia(__ib, __ic))
        else
          __res = __pack(next(__f, __R[__fb + 2]))
        end
      else
        __res = __pack(__f(__R[__fb + 1], __R[__fb + 2]))
      end
      for __i = 0, __fn - 1 do
        __R[__fb + 3 + __i] = __res[__i + 1]
      end
      __R[__fb + 2] = __res[1]

    elseif __op == __FALL then
      __pc = __proto.tmap[__ins[2]] or __error("astra vm: bad state")

    elseif __op == __BR then
      __pc = __proto.tmap[__ins[2]] or __error("astra vm: bad state")
      __gd = __gd + 1
      if __gd >= __GP then __gd = 0; __guard() end

    elseif __op == __BRF then
      if not __R[__ins[2]] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRT then
      if __R[__ins[2]] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRNIL then
      if __R[__ins[2]] == nil then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRFO then
      if __xor16(__SA, __proto.tkey or 0) % 251 ~= __proto.opq then
        __error("astra vm: corrupt opaque branch")
      end
      if not __R[__ins[2]] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRTO then
      if __xor16(__SA, __proto.tkey or 0) % 251 ~= __proto.opq then
        __error("astra vm: corrupt opaque branch")
      end
      if __R[__ins[2]] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRNILO then
      if __xor16(__SA, __proto.tkey or 0) % 251 ~= __proto.opq then
        __error("astra vm: corrupt opaque branch")
      end
      if __R[__ins[2]] == nil then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __FORPREPX then
      local __fb = __ins[2]
      local __init = __R[__fb]
      local __limit = __R[__fb + 1]
      local __step = __R[__fb + 2]
      if __step == 0 then __error("'for' step is zero") end
      if (__step > 0 and __init > __limit) or (__step < 0 and __init < __limit) then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __R[__fb + 3] = __init
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __FORLOOPX then
      local __fb = __ins[2]
      local __cur = __R[__fb] + __R[__fb + 2]
      local __limit = __R[__fb + 1]
      local __step = __R[__fb + 2]
      if (__step > 0 and __cur <= __limit) or (__step < 0 and __cur >= __limit) then
        __R[__fb] = __cur
        __R[__fb + 3] = __cur
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
        __gd = __gd + 1
        if __gd >= __GP then __gd = 0; __guard() end
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __ADDK then
      __R[__ins[2]] = __R[__ins[3]] + __K[__ins[4] + 1]

    else
      error("astra vm: bad opcode " .. tostring(__op))
    end
  end
end

local __ROOT = __boot()
local __MAIN = __make(__ROOT, {})

local function __topHandler(__e)
  local __key = __cokey()
  return __mapMsg(__e, __key, 0)
end

local function __topRun(...)
  local __r = __pack(__xpcall(__MAIN, __topHandler, ...))
  if __r[1] then return __unpack(__r, 2, __r.n) end
  return __error(__r[2], 0)
end

return __topRun(...)