-- Decode the header meta blob: alphabet, chunk order, key shares, payload
-- checksum/length and canonical opcode ids. Mirrors seal() in encode.mjs.
do
  local __ms, __mi = __META, 1
  local function __mrb()
    local __b = __byte(__ms, __mi)
    __mi = __mi + 1
    return __b
  end
  local function __mru()
    local __v, __m = 0, 1
    while true do
      local __b = __mrb()
      __v = __v + (__b % 128) * __m
      if __b < 128 then return __v end
      __m = __m * 128
    end
  end
  -- Container v2 header: magic "ASTR", version byte, flags, 16-byte build id.
  if __mrb() ~= 65 or __mrb() ~= 83 or __mrb() ~= 84 or __mrb() ~= 82 then
    __error("astra vm: bad container magic")
  end
  if __mrb() ~= 2 then __error("astra vm: unsupported container version") end
  __MFLAGS = __mrb()
  for __k = 1, 16 do __mrb() end
  local __al = {}
  for __k = 1, 64 do __al[__k] = __char(__mrb()) end
  __ALPHA = __concat(__al)
  local __oc = __mru()
  __ORDER = {}
  for __k = 1, __oc do __ORDER[__k] = __mru() end
  __KD = {}
  for __k = 1, 33 do
    local __lo = __mrb()
    local __hi = __mrb()
    __KD[__k] = __lo + __hi * 256
  end
  __CK = __mru()
  __CN = __mru()
  local __canon = {}
  __OPSET = {}
  for __k = 1, 77 do
    local __cid = __mru()
    if __type(__cid) ~= "number" or __cid < 0 or __OPSET[__cid] then
      __error("astra vm: corrupt opcode table")
    end
    __canon[__k] = __cid
    __OPSET[__cid] = __k
  end
  __MOVE, __LOADK, __LOADNIL, __LOADBOOL, __VARARG,
  __GETGLOBAL, __SETGLOBAL, __GETUPVAL, __SETUPVAL,
  __GETTABLE, __SETTABLE, __GETFIELD, __SETFIELD, __SETINT, __SELF,
  __NEWTABLE, __SETLIST, __APPENDMULTI, __APPEND1,
  __ADD, __SUB, __MUL, __DIV, __IDIV, __MOD, __POW, __CONCAT,
  __UNM, __NOT, __LEN, __BNOT, __BAND, __BOR, __BXOR, __SHL, __SHR,
  __EQ, __NE, __LT, __LE, __GT, __GE,
  __JMP, __JMPF, __JMPT, __JMPNIL,
  __CALL, __CALLU, __RETURN, __CLOSURE, __CLOSE,
  __FORPREP, __FORLOOP, __FORCALL,
  __ADDK, __SUBK, __MULK, __DIVK, __IDIVK, __MODK, __POWK,
  __LTK, __LEK, __GTK, __GEK, __EQK, __NEK,
  __BR, __BRF, __BRT, __BRNIL, __FORPREPX, __FORLOOPX, __FALL,
  __BRFO, __BRTO, __BRNILO = __unpack(__canon)
  -- Per-build superopcode selection: fused kernel indices and their
  -- canonical opcode ids. Both tables are validated for bounds/uniqueness.
  local __nsup = __mru()
  if __type(__nsup) ~= "number" or __nsup < 0 or __nsup > 5 then
    __error("astra vm: corrupt superopcode table")
  end
  __NS = __nsup
  local __supKinds, __seenKind = {}, {}
  for __k = 1, __nsup do
    local __kind = __mru()
    if __type(__kind) ~= "number" or __kind < 0 or __kind > 4 or __seenKind[__kind] then
      __error("astra vm: corrupt superopcode table")
    end
    __supKinds[__k] = __kind
    __seenKind[__kind] = true
  end
  for __k = 1, __nsup do
    local __cid = __mru()
    if __type(__cid) ~= "number" or __cid < 0 or __cid > 65535
        or __OPSET[__cid] or __SUP[__cid] then
      __error("astra vm: corrupt superopcode table")
    end
    __SUP[__cid] = __supKinds[__k]
  end
  local __sn = __mru()
  local __sb = {}
  for __k = 1, __sn do __sb[__k] = __char(__mrb()) end
  __SRC = __concat(__sb)
  __GP = __mru()
  if __type(__GP) ~= "number" or __GP < 50000 or __GP > 2000000 then
    __error("astra vm: corrupt guard period")
  end
  __META = nil
end
