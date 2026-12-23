-- Astra VM v2 runtime.
-- Header supplies __META and __CHUNKS; everything else (alphabet, order, key
-- shares, checksum, opcode ids) is decoded from __META here. Every
-- __identifier is renamed per build by encode.mjs.

local __table = table
local __string = string
local __math = math
local __coroutine = coroutine
local __debug = debug
local __unpack = table.unpack or unpack
local __concat = string.concat or table.concat
local __char = string.char
local __byte = string.byte
local __floor = math.floor
local __pcall = pcall
local __xpcall = xpcall
local __error = error
local __assert = assert
local __tostr = tostring
local __tonum = tonumber
local __type = type
local __select = select
local __load = load or loadstring
local __rawget = rawget
local __rawset = rawset
local __getmeta = getmetatable
local __setmeta = setmetatable
local __sub = string.sub
local __find = string.find
local __slen = string.len
local __running = coroutine.running
local __coreResume = coroutine.resume
local __coreWrap = coroutine.wrap
local __ENV = (getfenv and getfenv(1)) or _ENV or _G
local __ORIG = {
  pcall = __pcall, xpcall = __xpcall, error = __error, assert = __assert,
  tostring = __tostr, tonumber = __tonum, select = __select, type = __type,
  load = __load, string = __string, table = __table, math = __math,
  coroutine = __coroutine, debug = __debug, _G = __ENV._G,
}

local function __pack(...)
  return { n = __select("#", ...), ... }
end

local __ORDER, __ALPHA, __KD, __CK, __CN, __SRC, __OPSET, __RTSRC, __RTFULL, __GP, __MFLAGS
local __MOVE, __LOADK, __LOADNIL, __LOADBOOL, __VARARG
local __GETGLOBAL, __SETGLOBAL, __GETUPVAL, __SETUPVAL
local __GETTABLE, __SETTABLE, __GETFIELD, __SETFIELD, __SETINT, __SELF
local __NEWTABLE, __SETLIST, __APPENDMULTI, __APPEND1
local __ADD, __SUB, __MUL, __DIV, __IDIV, __MOD, __POW, __CONCAT
local __UNM, __NOT, __LEN, __BNOT, __BAND, __BOR, __BXOR, __SHL, __SHR
local __EQ, __NE, __LT, __LE, __GT, __GE
local __JMP, __JMPF, __JMPT, __JMPNIL
local __CALL, __CALLU, __RETURN, __CLOSURE, __CLOSE
local __FORPREP, __FORLOOP, __FORCALL
local __ADDK, __SUBK, __MULK, __DIVK, __IDIVK, __MODK, __POWK
local __LTK, __LEK, __GTK, __GEK, __EQK, __NEK
local __BR, __BRF, __BRT, __BRNIL, __FORPREPX, __FORLOOPX, __FALL
local __BRFO, __BRTO, __BRNILO
-- Superopcode dispatch table: canonical opcode id -> fused kernel index 0..4.
local __SUP = {}
local __NS = 0
local __SELFDEF, __SUPFN
