// Lua / Luau lexer. Produces a flat token array; every token carries its line.

const KEYWORDS = new Set([
  "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
  "if", "in", "local", "nil", "not", "or", "repeat", "return", "then", "true",
  "until", "while",
]);

// Longest first so `..=` wins over `..` and `.`.
const OPS = [
  "...", "..=", "//=", "->", "<<", ">>", "//", "..", "==", "~=", "<=", ">=", "+=", "-=",
  "*=", "/=", "%=", "^=", "&=", "|=", "+", "-", "*", "/", "%", "^", "#", "&",
  "::", "|", "~", "<", ">", "=", "(", ")", "{", "}", "[", "]", ";", ":", ",", ".", "?",
];
const OP_SET = new Set(OPS);

export class LuaError extends Error {
  constructor(message, line) {
    super(line ? `line ${line}: ${message}` : message);
    this.line = line;
  }
}

function longBracket(text, pos, line) {
  // pos sits on '['. Returns { value, end, lines } or null when not a long bracket.
  let i = pos + 1;
  let eq = 0;
  while (text[i] === "=") {
    eq++;
    i++;
  }
  if (text[i] !== "[") return null;
  const open = i;
  let lines = 0;
  for (let j = open; j < i; j++) if (text[j] === "\n") lines++;
  const close = "]" + "=".repeat(eq) + "]";
  const end = text.indexOf(close, open + 1);
  if (end < 0) throw new LuaError("unfinished long string/comment", line);
  let body = text.slice(open + 1, end);
  if (body.startsWith("\r\n")) body = body.slice(2);
  else if (body.startsWith("\n")) body = body.slice(1);
  lines += (body.match(/\n/g) || []).length;
  return { value: body, end: end + close.length, lines };
}

/** Decode one escape sequence; `i` points at the character after the backslash. */
function readEscape(text, i, line) {
  const e = text[i];
  if (e === undefined) throw new LuaError("unfinished string", line);
  let out = "";
  switch (e) {
    case "n": out = "\n"; i++; break;
    case "t": out = "\t"; i++; break;
    case "r": out = "\r"; i++; break;
    case "a": out = "\x07"; i++; break;
    case "b": out = "\b"; i++; break;
    case "f": out = "\f"; i++; break;
    case "v": out = "\v"; i++; break;
    case "\\": out = "\\"; i++; break;
    case '"': out = '"'; i++; break;
    case "'": out = "'"; i++; break;
    case "`": out = "`"; i++; break;
    case "{": out = "{"; i++; break;
    case "}": out = "}"; i++; break;
    case "\n": out = "\n"; i++; break;
    case "\r":
      out = "\n";
      i += text[i + 1] === "\n" ? 2 : 1;
      break;
    case "x": {
      const hex = text.slice(i + 1, i + 3);
      if (!/^[0-9a-fA-F]{2}$/.test(hex)) throw new LuaError("bad \\x escape", line);
      out = String.fromCharCode(parseInt(hex, 16));
      i += 3;
      break;
    }
    case "z": {
      i++;
      while (i < text.length && /\s/.test(text[i])) i++;
      break;
    }
    case "u": {
      const m = /^\{([0-9a-fA-F]+)\}/.exec(text.slice(i + 1));
      if (!m) throw new LuaError("bad \\u escape", line);
      const cp = parseInt(m[1], 16);
      // Lua strings are byte strings; encode the code point as UTF-8.
      if (cp < 0x80) out = String.fromCharCode(cp);
      else if (cp < 0x800) out = String.fromCharCode(0xc0 | (cp >> 6), 0x80 | (cp & 63));
      else if (cp < 0x10000) {
        out = String.fromCharCode(0xe0 | (cp >> 12), 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
      } else {
        out = String.fromCharCode(
          0xf0 | (cp >> 18),
          0x80 | ((cp >> 12) & 63),
          0x80 | ((cp >> 6) & 63),
          0x80 | (cp & 63),
        );
      }
      i += m[0].length + 1;
      break;
    }
    default: {
      if (e >= "0" && e <= "9") {
        let digits = "";
        for (let k = 0; k < 3 && text[i] >= "0" && text[i] <= "9"; k++) digits += text[i++];
        const code = Number(digits);
        if (code > 255) throw new LuaError("decimal escape too large", line);
        out = String.fromCharCode(code);
      } else {
        throw new LuaError(`invalid escape \\${e}`, line);
      }
    }
  }
  return { value: out, next: i };
}

function readString(text, pos, quote, line) {
  let i = pos + 1;
  let out = "";
  while (true) {
    if (i >= text.length) throw new LuaError("unfinished string", line);
    const c = text[i];
    if (c === quote) return { value: out, end: i + 1 };
    if (c === "\n" || c === "\r") throw new LuaError("unfinished string", line);
    if (c !== "\\") {
      out += c;
      i++;
      continue;
    }
    const esc = readEscape(text, i + 1, line);
    out += esc.value;
    i = esc.next;
  }
}

function skipLongBracket(text, pos) {
  // pos sits on '['; returns end index after the closing bracket or -1.
  let i = pos + 1;
  let eq = 0;
  while (text[i] === "=") { eq++; i++; }
  if (text[i] !== "[") return -1;
  const close = "]" + "=".repeat(eq) + "]";
  const end = text.indexOf(close, i + 1);
  return end < 0 ? text.length : end + close.length;
}

/** Find the `}` that closes an interpolation expression starting after `{`. */
function findInterpEnd(text, pos, line) {
  let i = pos;
  let depth = 1;
  const n = text.length;
  while (i < n) {
    const c = text[i];
    if (c === "'" || c === '"') {
      i++;
      while (i < n && text[i] !== c) {
        if (text[i] === "\\") i++;
        i++;
      }
      i++;
      continue;
    }
    if (c === "`") {
      i = skipBacktick(text, i, line).end;
      continue;
    }
    if (c === "[" && (text[i + 1] === "[" || text[i + 1] === "=")) {
      const end = skipLongBracket(text, i);
      if (end >= 0) { i = end; continue; }
    }
    if (c === "-" && text[i + 1] === "-") {
      if (text[i + 2] === "[") {
        const end = skipLongBracket(text, i + 2);
        if (end >= 0) { i = end; continue; }
      }
      while (i < n && text[i] !== "\n") i++;
      continue;
    }
    if (c === "{") depth++;
    else if (c === "}") {
      depth--;
      if (depth === 0) return i;
    }
    i++;
  }
  throw new LuaError("unfinished interpolated string", line);
}

/** Scan a backtick string to locate its closing backtick (brace/string aware). */
function skipBacktick(text, pos, line) {
  let i = pos + 1;
  let lineAt = line;
  const n = text.length;
  while (i < n) {
    const c = text[i];
    if (c === "\\") { i += 2; continue; }
    if (c === "`") return { end: i + 1, line: lineAt };
    if (c === "{") {
      const end = findInterpEnd(text, i + 1, lineAt);
      lineAt += (text.slice(i, end).match(/\n/g) || []).length;
      i = end + 1;
      continue;
    }
    if (c === "\n") lineAt++;
    i++;
  }
  throw new LuaError("unfinished interpolated string", line);
}

function lexInterp(text, pos, line, tokens) {
  const n = text.length;
  const startLine = line;
  let i = pos + 1;
  let curLine = line;
  let cur = "";
  let hadExpr = false;
  while (i < n) {
    const c = text[i];
    if (c === "`") {
      if (!hadExpr) tokens.push({ t: "str", v: cur, line: startLine });
      else tokens.push({ t: "imark", v: cur, more: false, line: curLine });
      return { end: i + 1, line: curLine };
    }
    if (c === "\n") {
      cur += "\n";
      curLine++;
      i++;
      continue;
    }
    if (c === "\\") {
      const esc = readEscape(text, i + 1, curLine);
      cur += esc.value;
      curLine += (esc.value.match(/\n/g) || []).length;
      i = esc.next;
      continue;
    }
    if (c === "{") {
      if (!hadExpr) {
        tokens.push({ t: "istart", v: cur, line: startLine });
        hadExpr = true;
      } else {
        tokens.push({ t: "imark", v: cur, more: true, line: curLine });
      }
      cur = "";
      const end = findInterpEnd(text, i + 1, curLine);
      const exprSrc = text.slice(i + 1, end);
      const exprLine = curLine;
      const inner = lex(exprSrc, exprLine);
      for (const tok of inner) {
        if (tok.t !== "eof") tokens.push(tok);
      }
      curLine += (exprSrc.match(/\n/g) || []).length;
      i = end + 1;
      continue;
    }
    cur += c;
    i++;
  }
  throw new LuaError("unfinished interpolated string", startLine);
}

function readNumber(text, pos) {
  let i = pos;
  const isDigit = (c) => c >= "0" && c <= "9";
  if (text[i] === "0" && (text[i + 1] === "x" || text[i + 1] === "X")) {
    i += 2;
    while (i < text.length && /[0-9a-fA-F_]/.test(text[i])) i++;
  } else if (text[i] === "0" && (text[i + 1] === "b" || text[i + 1] === "B")) {
    i += 2;
    while (i < text.length && /[01_]/.test(text[i])) i++;
  } else {
    while (isDigit(text[i]) || text[i] === "_") i++;
    if (text[i] === "." && text[i + 1] !== ".") {
      i++;
      while (isDigit(text[i]) || text[i] === "_") i++;
    }
    if (text[i] === "e" || text[i] === "E") {
      i++;
      if (text[i] === "+" || text[i] === "-") i++;
      while (isDigit(text[i])) i++;
    }
  }
  const raw = text.slice(pos, i);
  const clean = raw.replace(/_/g, "");
  let value;
  if (/^0[xX]/.test(clean)) value = parseInt(clean.slice(2), 16);
  else if (/^0[bB]/.test(clean)) value = parseInt(clean.slice(2), 2);
  else value = Number(clean);
  if (Number.isNaN(value)) throw new LuaError(`malformed number '${raw}'`);
  return { value, end: i };
}

export function lex(text, baseLine = 1) {
  text = text.replace(/^\uFEFF/, "").replace(/\r\n/g, "\n").replace(/\r/g, "\n");
  const tokens = [];
  let pos = 0;
  let line = baseLine;
  const n = text.length;

  while (pos < n) {
    const c = text[pos];
    if (c === "\n") {
      line++;
      pos++;
      continue;
    }
    if (c === " " || c === "\t" || c === "\f" || c === "\v") {
      pos++;
      continue;
    }
    if (c === "-" && text[pos + 1] === "-") {
      const lb = longBracket(text, pos + 2, line);
      if (lb) {
        line += lb.lines;
        pos = lb.end;
      } else {
        while (pos < n && text[pos] !== "\n") pos++;
      }
      continue;
    }
    if (c === "[") {
      const lb = longBracket(text, pos, line);
      if (lb) {
        tokens.push({ t: "str", v: lb.value, line });
        line += lb.lines;
        pos = lb.end;
        continue;
      }
    }
    if (c === '"' || c === "'") {
      const s = readString(text, pos, c, line);
      tokens.push({ t: "str", v: s.value, line });
      line += (s.value.match(/\n/g) || []).length;
      pos = s.end;
      continue;
    }
    if ((c >= "0" && c <= "9") || (c === "." && text[pos + 1] >= "0" && text[pos + 1] <= "9")) {
      const num = readNumber(text, pos);
      tokens.push({ t: "num", v: num.value, line });
      pos = num.end;
      continue;
    }
    if (/[A-Za-z_]/.test(c)) {
      let i = pos + 1;
      while (i < n && /[A-Za-z0-9_]/.test(text[i])) i++;
      const word = text.slice(pos, i);
      tokens.push({ t: KEYWORDS.has(word) ? "kw" : "name", v: word, line });
      pos = i;
      continue;
    }
    // Luau backtick interpolated strings: lex into istart / expr tokens / imark.
    if (c === "`") {
      const r = lexInterp(text, pos, line, tokens);
      line = r.line;
      pos = r.end;
      continue;
    }
    const three = text.slice(pos, pos + 3);
    const two = text.slice(pos, pos + 2);
    if (OP_SET.has(three)) {
      tokens.push({ t: "op", v: three, line });
      pos += 3;
      continue;
    }
    if (OP_SET.has(two)) {
      tokens.push({ t: "op", v: two, line });
      pos += 2;
      continue;
    }
    if (OP_SET.has(c)) {
      tokens.push({ t: "op", v: c, line });
      pos++;
      continue;
    }
    throw new LuaError(`unexpected character '${c}'`, line);
  }

  tokens.push({ t: "eof", v: "<eof>", line });
  return tokens;
}
