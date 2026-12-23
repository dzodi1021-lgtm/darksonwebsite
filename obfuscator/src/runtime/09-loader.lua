-- Base64 (shuffled alphabet, junk characters ignored) + outer cipher.
local function __decodeBlob()
  local __parts = {}
  for __i = 1, #__ORDER do
    __parts[__i] = __CHUNKS[__ORDER[__i]]
  end
  local __blob = __concat(__parts)
  local __amap = {}
  for __i = 1, 64 do
    __amap[__ALPHA:byte(__i)] = __i - 1
  end
  local __out = {}
  local __acc, __bits, __n = 0, 0, 0
  for __i = 1, #__blob do
    local __v = __amap[__blob:byte(__i)]
    if __v then
      __acc = __acc * 64 + __v
      __bits = __bits + 6
      while __bits >= 8 do
        __bits = __bits - 8
        local __pw = 2 ^ __bits
        local __by = __floor(__acc / __pw) % 256
        __acc = __acc % __pw
        __n = __n + 1
        __out[__n] = __by
      end
    end
  end
  return __cipher(__out, __n, __SA, __SB), __n
end

local __PROTOS = {}
local __SLICES = nil
local __RAW = nil

-- Decrypt and parse one prototype block on first use.
local function __loadProto(__idx)
  local __cached = __PROTOS[__idx]
  if __cached then return __cached end
  local __sl = __SLICES[__idx]
  if not __sl then error("astra vm: bad proto index") end
  local __a0 = (__IA + (__idx - 1) * 40503) % 65536
  local __b0 = (__IB + (__idx - 1) * 22441) % 65536
  local __a, __b = __a0, __b0
  local __ta = __xor16(__a0, 23130)
  local __tb = __xor16(__b0, 42405)
  local __ma = __xor16(__a0, 15420)
  local __mb = __xor16(__b0, 50115)
  local __blk = {}
  local __base = __sl[1]
  local __prev = 0
  for __i = 1, __sl[2] do
    __a = (__a * __A1 + __C1) % 65536
    __b = (__b * __A2 + __C2) % 65536
    local __k = __xor8(__floor(__a / 256), __floor(__b / 256))
    local __c = __RAW[__base + __i - 1]
    __blk[__i] = __xor8(__xor8(__ISB[__c], __k), __prev)
    __prev = __c
  end

  local __pos = 1
  -- String constants inside the block carry a second cipher stream.
  local function __rd()
    local __len
    __len, __pos = __readU(__blk, __pos)
    local __t = {}
    for __i = 1, __len do
      __ta = (__ta * __A1 + __C1) % 65536
      __tb = (__tb * __A2 + __C2) % 65536
      local __k = __xor8(__floor(__ta / 256), __floor(__tb / 256))
      __t[__i] = __char(__xor8(__blk[__pos], __k))
      __pos = __pos + 1
    end
    return __concat(__t)
  end

  -- Instruction operands: rolling XOR mask over zigzag varints.
  local function __rop()
    __ma = (__ma * __A1 + __C1) % 65536
    __mb = (__mb * __A2 + __C2) % 65536
    local __mask = __xor16(__ma, __mb)
    local __u
    __u, __pos = __readU(__blk, __pos)
    local __lo = __u % 65536
    __u = (__u - __lo) + __xor16(__lo, __mask)
    if __u % 2 == 0 then return __floor(__u / 2) end
    return -__floor((__u + 1) / 2)
  end

  local __proto = {}
  local __params
  __params, __pos = __readU(__blk, __pos)
  local __vararg = __blk[__pos]
  __pos = __pos + 1
  local __maxReg
  __maxReg, __pos = __readU(__blk, __pos)
  local __mode = __blk[__pos]
  __pos = __pos + 1
  if __mode == nil or __mode < 0 or __mode > 2 then
    __error("astra vm: corrupt dispatch mode")
  end

  local __nops
  __nops, __pos = __readU(__blk, __pos)
  if __nops ~= 77 + __NS then __error("astra vm: corrupt opcode table") end
  local __opmap = {}
  local __seenOp = {}
  for __i = 0, __nops - 1 do
    local __cid
    __cid, __pos = __readU(__blk, __pos)
    if (not __OPSET[__cid] and __SUP[__cid] == nil) or __seenOp[__cid] then
      __error("astra vm: corrupt opcode map")
    end
    __seenOp[__cid] = true
    __opmap[__i] = __cid
  end

  local __ncode
  __ncode, __pos = __readU(__blk, __pos)
  if __ncode < 1 or __ncode > 1000000 then __error("astra vm: corrupt code size") end
  local __code = {}
  local __lines = {}
  local __ln = 1
  -- Mode 2 carries a per-proto 16-bit XOR key; it is read after the
  -- instruction stream, stored, then applied when decoding token operands.
  local __tkey = 0
  for __i = 1, __ncode do
    local __byte = __blk[__pos]
    __pos = __pos + 1
    if __byte == nil or __byte < 0 or __byte >= __nops then
      __error("astra vm: corrupt instruction")
    end
    local __op = __opmap[__byte]
    if __op == nil or (not __OPSET[__op] and __SUP[__op] == nil) then
      __error("astra vm: corrupt instruction")
    end
    local __ca = __rop()
    local __cb = __rop()
    local __cc = __rop()
    local __dl = __rop()
    __ln = __ln + __dl
    if __ln < 1 or __ln > 100000000 then __error("astra vm: corrupt line map") end
    __code[__i] = { __op, __ca, __cb, __cc }
    __lines[__i] = __ln
  end

  -- Control-flow flattening metadata: per-proto key (mode 2), entry token and
  -- token -> block start map. Every dispatch edge is validated at load time.
  local __tmap = {}
  local __entry = 1
  if __mode ~= 0 then
    if __mode == 2 then
      __tkey = __rop()
      if __tkey <= 0 or __tkey > 65535 then __error("astra vm: corrupt token key") end
      for __i = 1, __ncode do
        local __ins = __code[__i]
        local __op = __ins[1]
        if __op == __BR or __op == __FALL then
          __ins[2] = __xor16(__ins[2], __tkey)
        elseif __op == __BRF or __op == __BRT or __op == __BRNIL
            or __op == __BRFO or __op == __BRTO or __op == __BRNILO
            or __op == __FORPREPX or __op == __FORLOOPX then
          __ins[3] = __xor16(__ins[3], __tkey)
          __ins[4] = __xor16(__ins[4], __tkey)
        end
      end
    end
    local __entTok = __rop()
    if __tkey > 0 then __entTok = __xor16(__entTok, __tkey) end
    local __nb = __rop()
    if __nb < 1 or __nb > __ncode then __error("astra vm: corrupt block map") end
    for __i = 1, __nb do
      local __tk = __rop()
      local __ix = __rop()
      if __tkey > 0 then __tk = __xor16(__tk, __tkey) end
      if __tk <= 0 or __tmap[__tk] ~= nil or __ix < 1 or __ix > __ncode then
        __error("astra vm: corrupt block map")
      end
      __tmap[__tk] = __ix
    end
    local __found = __tmap[__entTok]
    if not __found then __error("astra vm: missing entry state") end
    __entry = __found
    for __i = 1, __ncode do
      local __ins = __code[__i]
      local __op = __ins[1]
      if __op == __BR or __op == __FALL then
        if not __tmap[__ins[2]] then __error("astra vm: bad state edge") end
      elseif __op == __BRF or __op == __BRT or __op == __BRNIL
          or __op == __BRFO or __op == __BRTO or __op == __BRNILO
          or __op == __FORPREPX or __op == __FORLOOPX then
        if not __tmap[__ins[3]] or not __tmap[__ins[4]] then
          __error("astra vm: bad state edge")
        end
      end
    end
  end
  -- Opaque branch predicate constant (present for every dispatch mode).
  local __opq = __rop()
  if __type(__opq) ~= "number" or __opq < 0 or __opq > 250 then
    __error("astra vm: corrupt branch predicate")
  end

  local __nk
  __nk, __pos = __readU(__blk, __pos)
  local __k = {}
  for __i = 1, __nk do
    local __tag = __blk[__pos]
    __pos = __pos + 1
    if __tag == 1 or __tag == 2 then
      __k[__i] = tonumber(__rd())
    elseif __tag == 3 then
      __k[__i] = __rd()
    elseif __tag == 7 then
      local __pp
      __pp, __pos = __readU(__blk, __pos)
      if __pp < 1 or __pp > 100000 then __error("astra vm: bad split string") end
      local __chunks = {}
      for __ci = 1, __pp do
        __chunks[__ci] = __rd()
      end
      __k[__i] = __concat(__chunks)
    elseif __tag == 4 then
      __k[__i] = math.huge
    elseif __tag == 5 then
      __k[__i] = -math.huge
    elseif __tag == 6 then
      __k[__i] = 0 / 0
    elseif __tag == 8 then
      local __iv = __rop()
      if __type(__iv) ~= "number" then __error("astra vm: bad masked integer") end
      __k[__i] = __iv
    elseif __tag == 9 then
      local __hi = __rop()
      local __lo = __rop()
      if __type(__hi) ~= "number" or __type(__lo) ~= "number" then
        __error("astra vm: bad masked float")
      end
      if __hi < 0 or __lo < 0 or __hi > 4294967295 or __lo > 4294967295 then
        __error("astra vm: bad masked float")
      end
      local __sign = 1
      if __hi >= 2147483648 then __sign = -1; __hi = __hi - 2147483648 end
      local __exp = __floor(__hi / 1048576)
      local __mant = (__hi % 1048576) * 4294967296 + __lo
      if __exp == 2047 then
        __k[__i] = __mant ~= 0 and (0 / 0) or (__sign * math.huge)
      elseif __exp == 0 then
        __k[__i] = __sign * __mant * 2 ^ (-1074)
      else
        __k[__i] = __sign * (1 + __mant / 4503599627370496) * 2 ^ (__exp - 1023)
      end
    else
      error("astra vm: bad constant")
    end
  end

  local __nu
  __nu, __pos = __readU(__blk, __pos)
  local __ups = {}
  for __i = 1, __nu do
    local __kind = __blk[__pos]
    __pos = __pos + 1
    local __ui
    __ui, __pos = __readU(__blk, __pos)
    __ups[__i] = { __kind, __ui }
  end

  __proto.params = __params
  __proto.vararg = __vararg % 2 == 1
  __proto.flat = __vararg >= 2
  __proto.maxReg = __maxReg
  __proto.code = __code
  __proto.lines = __lines
  __proto.tmap = __tmap
  __proto.entry = __entry
  __proto.k = __k
  __proto.upvals = __ups
  __proto.tkey = __tkey
  __proto.opq = __opq
  __PROTOS[__idx] = __proto
  return __proto
end

local function __boot()
  __guard()
  local __raw, __n = __decodeBlob()
  if __n ~= __CN or __adler(__raw, __n) ~= __CK then
    error("astra vm: integrity check failed")
  end
  __RAW = __raw
  local __pos = 1
  local __count
  __count, __pos = __readU(__raw, __pos)
  local __slices = {}
  for __i = 1, __count do
    local __len
    __len, __pos = __readU(__raw, __pos)
    __slices[__i] = { __pos, __len }
    __pos = __pos + __len
  end
  if __pos - 1 > __n then error("astra vm: corrupt payload") end
  __SLICES = __slices
  -- Decode every prototype up front, then drop the blob and all key material
  -- so nothing encrypted or key-like stays reachable after startup.
  for __i = 1, __count do
    __loadProto(__i)
  end
  __RAW = nil
  __SLICES = nil
  __CHUNKS = nil
  __ORDER = nil
  __ALPHA = nil
  __KD = nil
  __CK = nil
  __CN = nil
  -- __SA is retained: opaque-branch handlers derive their predicate from it.
  __SB = nil
  __IA = nil
  __IB = nil
  __A1 = nil
  __C1 = nil
  __A2 = nil
  __C2 = nil
  __SCA = nil
  __SCC = nil
  __SCS = nil
  __ISB = nil
  __install()
  return __PROTOS[1]
end

local __execFlat, __execCell

local function __flatArgs(__proto, __ups, __args)
  local __R = {}
  local __nfixed = __proto.params
  for __i = 0, __nfixed - 1 do
    if __i + 1 <= __args.n then __R[__i] = __args[__i + 1] end
  end
  local __va, __van = nil, 0
  if __proto.vararg then
    __va = {}
    for __i = __nfixed + 1, __args.n do
      __van = __van + 1
      __va[__van] = __args[__i]
    end
  end
  return __execFlat(__proto, __ups, __R, __va, __van)
end

local function __makeFlat(__proto, __ups)
  local __n = __proto.params
  if __proto.vararg or __n > 4 then
    return function(...) return __flatArgs(__proto, __ups, __pack(...)) end
  end
  if __n == 0 then
    return function() return __execFlat(__proto, __ups, {}, nil, 0) end
  elseif __n == 1 then
    return function(__a)
      local __R = {}
      __R[0] = __a
      return __execFlat(__proto, __ups, __R, nil, 0)
    end
  elseif __n == 2 then
    return function(__a, __b)
      local __R = {}
      __R[0], __R[1] = __a, __b
      return __execFlat(__proto, __ups, __R, nil, 0)
    end
  elseif __n == 3 then
    return function(__a, __b, __c)
      local __R = {}
      __R[0], __R[1], __R[2] = __a, __b, __c
      return __execFlat(__proto, __ups, __R, nil, 0)
    end
  else
    return function(__a, __b, __c, __d)
      local __R = {}
      __R[0], __R[1], __R[2], __R[3] = __a, __b, __c, __d
      return __execFlat(__proto, __ups, __R, nil, 0)
    end
  end
end

local function __make(__proto, __ups)
  if __proto.flat then
    return __makeFlat(__proto, __ups)
  end
  return function(...)
    return __execCell(__proto, __ups, __pack(...))
  end
end

__execCell = function(__proto, __upvals, __args)
  local __R = {}
  local __maxr = __proto.maxReg
  for __i = 0, __maxr do __R[__i] = {} end

  local __nfixed = __proto.params
  for __i = 0, __nfixed - 1 do
    if __i + 1 <= __args.n then __R[__i][1] = __args[__i + 1] end
  end
  local __va = {}
  local __van = 0
  if __proto.vararg then
    for __i = __nfixed + 1, __args.n do
      __van = __van + 1
      __va[__van] = __args[__i]
    end
  end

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
        __R[__a][1] = __o
        __R[__a][1] = __o[__K[__ins[4] + 1]]
      elseif __sk == 1 then
        local __a = __ins[2]
        local __o = __upvals[__ins[3] + 1][1]
        __R[__a][1] = __o
        __R[__a][1] = __o[__K[__ins[4] + 1]]
      elseif __sk == 2 then
        __R[__ins[2]][1] = {}
        __R[__ins[3]][1] = __K[__ins[4] + 1]
      elseif __sk == 3 then
        local __pack = __ins[3]
        local __val = __K[__ins[4] + 1]
        __R[__pack % 1024][1] = __val
        __R[__ins[2]][1][__floor(__pack / 1024)] = __val
      elseif __sk == 4 then
        local __a = __ins[2]
        local __o = __R[__a][1]
        local __m = __o[__K[__ins[3] + 1]]
        __R[__a][1] = __m
        __R[__a + 1][1] = __o
        if __ins[4] == 0 then __m(__o) else __R[__a][1] = __m(__o) end
      else
        __error("astra vm: bad superopcode")
      end

    elseif __op == __MOVE then
      __R[__ins[2]][1] = __R[__ins[3]][1]

    elseif __op == __LOADK then
      __R[__ins[2]][1] = __K[__ins[3] + 1]

    elseif __op == __ADD then
      __R[__ins[2]][1] = __R[__ins[3]][1] + __R[__ins[4]][1]

    elseif __op == __ADDK then
      __R[__ins[2]][1] = __R[__ins[3]][1] + __K[__ins[4] + 1]

    elseif __op == __SUB then
      __R[__ins[2]][1] = __R[__ins[3]][1] - __R[__ins[4]][1]

    elseif __op == __SUBK then
      __R[__ins[2]][1] = __R[__ins[3]][1] - __K[__ins[4] + 1]

    elseif __op == __GETFIELD then
      __R[__ins[2]][1] = __R[__ins[3]][1][__K[__ins[4] + 1]]

    elseif __op == __GETTABLE then
      __R[__ins[2]][1] = __R[__ins[3]][1][__R[__ins[4]][1]]

    elseif __op == __SETFIELD then
      __R[__ins[3]][1][__K[__ins[4] + 1]] = __R[__ins[2]][1]

    elseif __op == __SETTABLE then
      __R[__ins[2]][1][__R[__ins[3]][1]] = __R[__ins[4]][1]

    elseif __op == __EQ then
      __R[__ins[2]][1] = __R[__ins[3]][1] == __R[__ins[4]][1]

    elseif __op == __EQK then
      __R[__ins[2]][1] = __R[__ins[3]][1] == __K[__ins[4] + 1]

    elseif __op == __NE then
      __R[__ins[2]][1] = __R[__ins[3]][1] ~= __R[__ins[4]][1]

    elseif __op == __NEK then
      __R[__ins[2]][1] = __R[__ins[3]][1] ~= __K[__ins[4] + 1]

    elseif __op == __LT then
      __R[__ins[2]][1] = __R[__ins[3]][1] < __R[__ins[4]][1]

    elseif __op == __LE then
      __R[__ins[2]][1] = __R[__ins[3]][1] <= __R[__ins[4]][1]

    elseif __op == __GT then
      __R[__ins[2]][1] = __R[__ins[3]][1] > __R[__ins[4]][1]

    elseif __op == __GE then
      __R[__ins[2]][1] = __R[__ins[3]][1] >= __R[__ins[4]][1]

    elseif __op == __LTK then
      __R[__ins[2]][1] = __R[__ins[3]][1] < __K[__ins[4] + 1]

    elseif __op == __LEK then
      __R[__ins[2]][1] = __R[__ins[3]][1] <= __K[__ins[4] + 1]

    elseif __op == __GTK then
      __R[__ins[2]][1] = __R[__ins[3]][1] > __K[__ins[4] + 1]

    elseif __op == __GEK then
      __R[__ins[2]][1] = __R[__ins[3]][1] >= __K[__ins[4] + 1]

    elseif __op == __JMPF then
      if not __R[__ins[3]][1] then __pc = __pc + __ins[2] end

    elseif __op == __JMP then
      local __d = __ins[2]
      __pc = __pc + __d
      if __d < 0 then
        __gd = __gd + 1
        if __gd >= __GP then __gd = 0; __guard() end
      end

    elseif __op == __JMPT then
      if __R[__ins[3]][1] then __pc = __pc + __ins[2] end

    elseif __op == __JMPNIL then
      if __R[__ins[3]][1] == nil then __pc = __pc + __ins[2] end

    elseif __op == __MUL then
      __R[__ins[2]][1] = __R[__ins[3]][1] * __R[__ins[4]][1]

    elseif __op == __MULK then
      __R[__ins[2]][1] = __R[__ins[3]][1] * __K[__ins[4] + 1]

    elseif __op == __DIV then
      __R[__ins[2]][1] = __R[__ins[3]][1] / __R[__ins[4]][1]

    elseif __op == __DIVK then
      __R[__ins[2]][1] = __R[__ins[3]][1] / __K[__ins[4] + 1]

    elseif __op == __MOD then
      __R[__ins[2]][1] = __R[__ins[3]][1] % __R[__ins[4]][1]

    elseif __op == __MODK then
      __R[__ins[2]][1] = __R[__ins[3]][1] % __K[__ins[4] + 1]

    elseif __op == __POW then
      __R[__ins[2]][1] = __R[__ins[3]][1] ^ __R[__ins[4]][1]

    elseif __op == __POWK then
      __R[__ins[2]][1] = __R[__ins[3]][1] ^ __K[__ins[4] + 1]

    elseif __op == __IDIV then
      local __x, __y = __R[__ins[3]][1], __R[__ins[4]][1]
      if __y == 0 then error("attempt to divide by zero") end
      __R[__ins[2]][1] = __floor(__x / __y)

    elseif __op == __IDIVK then
      local __y = __K[__ins[4] + 1]
      if __y == 0 then error("attempt to divide by zero") end
      __R[__ins[2]][1] = __floor(__R[__ins[3]][1] / __y)

    elseif __op == __CONCAT then
      __R[__ins[2]][1] = __R[__ins[3]][1] .. __R[__ins[4]][1]

    elseif __op == __UNM then
      __R[__ins[2]][1] = -__R[__ins[3]][1]

    elseif __op == __NOT then
      __R[__ins[2]][1] = not __R[__ins[3]][1]

    elseif __op == __LEN then
      __R[__ins[2]][1] = #__R[__ins[3]][1]

    elseif __op == __GETGLOBAL then
      __R[__ins[2]][1] = __ENV[__K[__ins[3] + 1]]

    elseif __op == __SETGLOBAL then
      __ENV[__K[__ins[3] + 1]] = __R[__ins[2]][1]

    elseif __op == __GETUPVAL then
      __R[__ins[2]][1] = __upvals[__ins[3] + 1][1]

    elseif __op == __SETUPVAL then
      __upvals[__ins[3] + 1][1] = __R[__ins[2]][1]

    elseif __op == __SELF then
      local __o = __R[__ins[2]][1]
      __R[__ins[2]][1] = __o[__K[__ins[4] + 1]]
      __R[__ins[3]][1] = __o

    elseif __op == __NEWTABLE then
      __R[__ins[2]][1] = {}

    elseif __op == __APPEND1 then
      local __t = __R[__ins[2]][1]
      __t[#__t + 1] = __R[__ins[3]][1]

    elseif __op == __APPENDMULTI then
      local __t = __R[__ins[2]][1]
      local __ab = __ins[3]
      local __idx = __ins[4] + 1
      for __i = __ab, __openTop - 1 do
        local __c = __R[__i]
        __t[__idx] = __c and __c[1]
        __idx = __idx + 1
      end

    elseif __op == __SETINT then
      __R[__ins[2]][1][__ins[3]] = __R[__ins[4]][1]

    elseif __op == __LOADNIL then
      local __a, __n = __ins[2], __ins[3]
      for __i = 0, __n - 1 do
        __R[__a + __i][1] = nil
      end

    elseif __op == __LOADBOOL then
      __R[__ins[2]][1] = __ins[3] ~= 0

    elseif __op == __VARARG then
      local __a, __n = __ins[2], __ins[3]
      if __n < 0 then
        for __i = 1, __van do
          local __idx = __a + __i - 1
          local __c = __R[__idx]
          if not __c then __c = {}; __R[__idx] = __c end
          __c[1] = __va[__i]
        end
        __openTop = __a + __van
      else
        for __i = 0, __n - 1 do
          __R[__a + __i][1] = __va[__i + 1]
        end
      end

    elseif __op == __BNOT then
      __R[__ins[2]][1] = __bnot(__R[__ins[3]][1])

    elseif __op == __BAND then
      __R[__ins[2]][1] = __band(__R[__ins[3]][1], __R[__ins[4]][1])

    elseif __op == __BOR then
      __R[__ins[2]][1] = __bor(__R[__ins[3]][1], __R[__ins[4]][1])

    elseif __op == __BXOR then
      __R[__ins[2]][1] = __bxor(__R[__ins[3]][1], __R[__ins[4]][1])

    elseif __op == __SHL then
      __R[__ins[2]][1] = __shl(__R[__ins[3]][1], __R[__ins[4]][1])

    elseif __op == __SHR then
      __R[__ins[2]][1] = __shr(__R[__ins[3]][1], __R[__ins[4]][1])

    elseif __op == __NE then
      __R[__ins[2]][1] = __R[__ins[3]][1] ~= __R[__ins[4]][1]

    elseif __op == __GT then
      __R[__ins[2]][1] = __R[__ins[3]][1] > __R[__ins[4]][1]

    elseif __op == __GE then
      __R[__ins[2]][1] = __R[__ins[3]][1] >= __R[__ins[4]][1]

    elseif __op == __CALL then
      local __a, __argc, __nres = __ins[2], __ins[3], __ins[4]
      local __f = __R[__a][1]
      local __nargs
      if __argc < 0 then
        __nargs = __openTop - (__a + 1)
        if __nargs < 0 then __nargs = 0 end
      else
        __nargs = __argc
      end
      local __res
      if __nargs == 0 then
        if __nres == 1 then
          __R[__a][1] = __f()
        elseif __nres == 0 then
          __f()
        else
          __res = __pack(__f())
        end
      elseif __nargs == 1 then
        local __c1 = __R[__a + 1]
        local __v1 = __c1 and __c1[1]
        if __nres == 1 then
          __R[__a][1] = __f(__v1)
        elseif __nres == 0 then
          __f(__v1)
        else
          __res = __pack(__f(__v1))
        end
      elseif __nargs == 2 then
        local __c1 = __R[__a + 1]
        local __c2 = __R[__a + 2]
        local __v1 = __c1 and __c1[1]
        local __v2 = __c2 and __c2[1]
        if __nres == 1 then
          __R[__a][1] = __f(__v1, __v2)
        elseif __nres == 0 then
          __f(__v1, __v2)
        else
          __res = __pack(__f(__v1, __v2))
        end
      elseif __nargs == 3 then
        local __c1 = __R[__a + 1]
        local __c2 = __R[__a + 2]
        local __c3 = __R[__a + 3]
        local __v1 = __c1 and __c1[1]
        local __v2 = __c2 and __c2[1]
        local __v3 = __c3 and __c3[1]
        if __nres == 1 then
          __R[__a][1] = __f(__v1, __v2, __v3)
        elseif __nres == 0 then
          __f(__v1, __v2, __v3)
        else
          __res = __pack(__f(__v1, __v2, __v3))
        end
      else
        local __av = {}
        for __i = 1, __nargs do
          local __c = __R[__a + __i]
          __av[__i] = __c and __c[1]
        end
        if __nres == 1 then
          __R[__a][1] = __f(__unpack(__av, 1, __nargs))
        elseif __nres == 0 then
          __f(__unpack(__av, 1, __nargs))
        else
          __res = __pack(__f(__unpack(__av, 1, __nargs)))
        end
      end
      if __res then
        local __rn = __res.n
        if __nres < 0 then
          for __i = 1, __rn do
            local __idx = __a + __i - 1
            local __c = __R[__idx]
            if not __c then __c = {}; __R[__idx] = __c end
            __c[1] = __res[__i]
          end
          __openTop = __a + __rn
        elseif __nres > 1 then
          for __i = 1, __nres do
            local __idx = __a + __i - 1
            local __c = __R[__idx]
            if not __c then __c = {}; __R[__idx] = __c end
            __c[1] = __res[__i]
          end
        end
      end

    elseif __op == __CALLU then
      local __a, __pk = __ins[2], __ins[4]
      local __f = __upvals[__ins[3] + 1][1]
      local __argc = __pk % 256 - 1
      local __nres = __floor(__pk / 256) - 1
      local __nargs
      if __argc < 0 then
        __nargs = __openTop - (__a + 1)
        if __nargs < 0 then __nargs = 0 end
      else
        __nargs = __argc
      end
      local __res
      if __nargs == 0 then
        if __nres == 1 then
          __R[__a][1] = __f()
        elseif __nres == 0 then
          __f()
        else
          __res = __pack(__f())
        end
      elseif __nargs == 1 then
        local __c1 = __R[__a + 1]
        local __v1 = __c1 and __c1[1]
        if __nres == 1 then
          __R[__a][1] = __f(__v1)
        elseif __nres == 0 then
          __f(__v1)
        else
          __res = __pack(__f(__v1))
        end
      elseif __nargs == 2 then
        local __c1 = __R[__a + 1]
        local __c2 = __R[__a + 2]
        local __v1 = __c1 and __c1[1]
        local __v2 = __c2 and __c2[1]
        if __nres == 1 then
          __R[__a][1] = __f(__v1, __v2)
        elseif __nres == 0 then
          __f(__v1, __v2)
        else
          __res = __pack(__f(__v1, __v2))
        end
      else
        local __av = {}
        for __i = 1, __nargs do
          local __c = __R[__a + __i]
          __av[__i] = __c and __c[1]
        end
        if __nres == 1 then
          __R[__a][1] = __f(__unpack(__av, 1, __nargs))
        elseif __nres == 0 then
          __f(__unpack(__av, 1, __nargs))
        else
          __res = __pack(__f(__unpack(__av, 1, __nargs)))
        end
      end
      if __res then
        local __rn = __res.n
        if __nres < 0 then
          for __i = 1, __rn do
            local __idx = __a + __i - 1
            local __c = __R[__idx]
            if not __c then __c = {}; __R[__idx] = __c end
            __c[1] = __res[__i]
          end
          __openTop = __a + __rn
        elseif __nres > 1 then
          for __i = 1, __nres do
            local __idx = __a + __i - 1
            local __c = __R[__idx]
            if not __c then __c = {}; __R[__idx] = __c end
            __c[1] = __res[__i]
          end
        end
      end

    elseif __op == __RETURN then
      local __a, __nret = __ins[2], __ins[3]
      if __nret < 0 then
        __nret = __openTop - __a
      end
      __st[__fi] = nil
      if __nret <= 0 then return end
      if __nret == 1 then
        local __c = __R[__a]
        return __c and __c[1]
      end
      local __out = {}
      for __i = 0, __nret - 1 do
        local __c = __R[__a + __i]
        __out[__i + 1] = __c and __c[1]
      end
      return __unpack(__out, 1, __nret)

    elseif __op == __CLOSURE then
      local __child = __loadProto(__ins[3] + 1)
      local __ups = __child.upvals
      local __cells = {}
      for __i = 1, #__ups do
        local __u = __ups[__i]
        if __u[1] == 0 then
          local __c = __R[__u[2]]
          if not __c then __c = {}; __R[__u[2]] = __c end
          __cells[__i] = __c
        else
          __cells[__i] = __upvals[__u[2] + 1]
        end
      end
      __R[__ins[2]][1] = __make(__child, __cells)

    elseif __op == __CLOSE then
      for __i = __ins[2], __maxr do
        __R[__i] = {}
      end

    elseif __op == __FORPREP then
      local __fb = __ins[3]
      local __init = __R[__fb][1]
      local __limit = __R[__fb + 1][1]
      local __step = __R[__fb + 2][1]
      if __step == 0 then error("'for' step is zero") end
      if (__step > 0 and __init > __limit) or (__step < 0 and __init < __limit) then
        __pc = __pc + __ins[2]
      else
        __R[__fb + 3][1] = __init
      end

    elseif __op == __FORLOOP then
      local __fb = __ins[3]
      local __cur = __R[__fb][1] + __R[__fb + 2][1]
      local __limit = __R[__fb + 1][1]
      local __step = __R[__fb + 2][1]
      if (__step > 0 and __cur <= __limit) or (__step < 0 and __cur >= __limit) then
        __R[__fb][1] = __cur
        __R[__fb + 3][1] = __cur
        __pc = __pc + __ins[2]
        __gd = __gd + 1
        if __gd >= __GP then __gd = 0; __guard() end
      end

    elseif __op == __FORCALL then
      local __fb, __fn = __ins[2], __ins[3]
      local __f = __R[__fb][1]
      local __res
      if __type(__f) == "table" then
        -- Luau generalized iteration: `for k, v in t do` uses __iter when
        -- present, otherwise `next`.
        local __mt = getmetatable(__f)
        local __it = __mt and __mt.__iter
        if __it ~= nil then
          local __a, __b, __c = __it(__f)
          if __type(__a) == "function" then
            __R[__fb][1] = __a
            __R[__fb + 1][1] = __b
            __R[__fb + 2][1] = __c
            __res = __pack(__a(__b, __c))
          else
            __res = __pack(__a(__b, __c))
          end
        else
          __res = __pack(next(__f, __R[__fb + 2][1]))
        end
      else
        __res = __pack(__f(__R[__fb + 1][1], __R[__fb + 2][1]))
      end
      for __i = 0, __fn - 1 do
        local __idx = __fb + 3 + __i
        local __c = __R[__idx]
        if not __c then __c = {}; __R[__idx] = __c end
        __c[1] = __res[__i + 1]
      end
      __R[__fb + 2][1] = __res[1]

    elseif __op == __FALL then
      __pc = __proto.tmap[__ins[2]] or __error("astra vm: bad state")

    elseif __op == __BR then
      __pc = __proto.tmap[__ins[2]] or __error("astra vm: bad state")
      __gd = __gd + 1
      if __gd >= __GP then __gd = 0; __guard() end

    elseif __op == __BRF then
      if not __R[__ins[2]][1] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRT then
      if __R[__ins[2]][1] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRNIL then
      if __R[__ins[2]][1] == nil then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRFO then
      if __xor16(__SA, __proto.tkey or 0) % 251 ~= __proto.opq then
        __error("astra vm: corrupt opaque branch")
      end
      if not __R[__ins[2]][1] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRTO then
      if __xor16(__SA, __proto.tkey or 0) % 251 ~= __proto.opq then
        __error("astra vm: corrupt opaque branch")
      end
      if __R[__ins[2]][1] then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __BRNILO then
      if __xor16(__SA, __proto.tkey or 0) % 251 ~= __proto.opq then
        __error("astra vm: corrupt opaque branch")
      end
      if __R[__ins[2]][1] == nil then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __FORPREPX then
      local __fb = __ins[2]
      local __init = __R[__fb][1]
      local __limit = __R[__fb + 1][1]
      local __step = __R[__fb + 2][1]
      if __step == 0 then __error("'for' step is zero") end
      if (__step > 0 and __init > __limit) or (__step < 0 and __init < __limit) then
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
      else
        __R[__fb + 3][1] = __init
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    elseif __op == __FORLOOPX then
      local __fb = __ins[2]
      local __cur = __R[__fb][1] + __R[__fb + 2][1]
      local __limit = __R[__fb + 1][1]
      local __step = __R[__fb + 2][1]
      if (__step > 0 and __cur <= __limit) or (__step < 0 and __cur >= __limit) then
        __R[__fb][1] = __cur
        __R[__fb + 3][1] = __cur
        __pc = __proto.tmap[__ins[4]] or __error("astra vm: bad state")
        __gd = __gd + 1
        if __gd >= __GP then __gd = 0; __guard() end
      else
        __pc = __proto.tmap[__ins[3]] or __error("astra vm: bad state")
      end

    else
      error("astra vm: bad opcode " .. tostring(__op))
    end
  end
end
