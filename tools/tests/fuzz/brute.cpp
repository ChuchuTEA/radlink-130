// Exhaustive check of "one part of the chip is lost" for small gate-level circuits. Nothing here comes from lanecheck: it has its own reader for the Liberty file
// and for the Verilog. It enumerates every healthy state after the reset and every pair (healthy state, state of the damaged copy) that can be reached, with every
// input, and compares that with a list of claims. fuzz.py writes the claims.
#include <bits/stdc++.h>
using namespace std;
typedef uint64_t u64;
typedef unsigned int u32;

[[noreturn]] static void die(const string &s) { throw runtime_error(s); }

// ---------------------------------------------------------------- Liberty
struct Node { int op; int a, b; string v; };  // op: 'c' const (a), 'v' var, '!' '&' '|' '^'
struct Func {
  vector<Node> e; int root = -1;
};
struct FuncParser {
  string s; size_t i = 0; Func f;
  void ws() { while (i < s.size() && isspace((unsigned char)s[i])) i++; }
  int add(int op, int a, int b, string v = "") { f.e.push_back({op, a, b, v}); return f.e.size() - 1; }
  int prim() {
    ws();
    int r;
    if (i >= s.size()) die("empty expression in " + s);
    if (s[i] == '(') { i++; r = orx(); ws(); if (i >= s.size() || s[i] != ')') die("missing ) in " + s); i++; }
    else if (s[i] == '!') { i++; r = add('!', prim(), -1); }
    else if (s[i] == '0' || s[i] == '1') { r = add('c', s[i] - '0', -1); i++; }
    else { size_t j = i; while (j < s.size() && (isalnum((unsigned char)s[j]) || s[j] == '_')) j++; if (j == i) die("bad char in " + s); r = add('v', -1, -1, s.substr(i, j - i)); i = j; }
    ws();
    while (i < s.size() && s[i] == '\'') { i++; r = add('!', r, -1); ws(); }
    return r;
  }
  int xorx() { int r = prim(); ws(); while (i < s.size() && s[i] == '^') { i++; r = add('^', r, prim()); ws(); } return r; }
  int andx() { int r = xorx(); ws(); while (i < s.size() && (s[i] == '&' || s[i] == '*')) { i++; r = add('&', r, xorx()); ws(); } return r; }
  int orx() { int r = andx(); ws(); while (i < s.size() && (s[i] == '|' || s[i] == '+')) { i++; r = add('|', r, andx()); ws(); } return r; }
};
static Func parse_func(const string &s) { FuncParser p; p.s = s; p.f.root = -1; int r = p.orx(); p.ws(); if (p.i != s.size()) die("junk in " + s); p.f.root = r; return p.f; }

struct CellType {
  string name; map<string, char> dir; map<string, Func> fn;  // output pin -> function
  bool ff = false; string iq, iqn; Func clk, next; bool has_clear = false, has_preset = false; Func clear, preset; char var1 = 0;
  bool latch = false;
};
struct Group { string name; vector<string> args; map<string, string> attr; vector<Group> kids; };
struct LibParser {
  string t; size_t i = 0;
  void ws() { while (i < t.size() && isspace((unsigned char)t[i])) i++; }
  string word() {
    ws();
    if (i < t.size() && t[i] == '"') { size_t j = t.find('"', i + 1); string r = t.substr(i + 1, j - i - 1); i = j + 1; return r; }
    size_t j = i; while (j < t.size() && !isspace((unsigned char)t[j]) && !strchr("(){};:,\"", t[j])) j++;
    string r = t.substr(i, j - i); i = j; return r;
  }
  void body(Group &g) {
    for (;;) {
      ws(); if (i >= t.size()) return;
      if (t[i] == '}') { i++; return; }
      if (t[i] == ';') { i++; continue; }
      string n = word(); ws();
      if (t[i] == ':') { i++; string v = word(); ws(); g.attr[n] = v; if (t[i] == ';') i++; }
      else if (t[i] == '(') {
        i++; Group k; k.name = n; for (;;) { ws(); if (t[i] == ')') { i++; break; } if (t[i] == ',') { i++; continue; } k.args.push_back(word()); }
        ws(); if (i < t.size() && t[i] == '{') { i++; body(k); g.kids.push_back(k); } else if (i < t.size() && t[i] == ';') i++;
      } else die("liberty: unexpected text near " + t.substr(i, 40));
    }
  }
};
static map<string, CellType> LIB;
static void read_lib(const string &fn) {
  ifstream f(fn); if (!f) die("cannot open " + fn); stringstream ss; ss << f.rdbuf(); string t = ss.str(), u;
  for (size_t i = 0; i < t.size();) { if (t.compare(i, 2, "/*") == 0) { i = t.find("*/", i) + 2; } else u += t[i++]; }
  LibParser p; p.t = u; Group root; p.body(root);
  for (auto &l : root.kids) for (auto &c : l.kids) if (c.name == "cell") {
    CellType ct; ct.name = c.args.at(0);
    for (auto &k : c.kids) {
      if (k.name == "pin") { char d = k.attr["direction"] == "input" ? 'i' : k.attr["direction"] == "output" ? 'o' : 'x'; ct.dir[k.args[0]] = d; if (k.attr.count("function")) ct.fn[k.args[0]] = parse_func(k.attr["function"]); }
      if (k.name == "ff") {
        ct.ff = true; ct.iq = k.args.at(0); ct.iqn = k.args.at(1); ct.clk = parse_func(k.attr.at("clocked_on")); ct.next = parse_func(k.attr.at("next_state"));
        if (k.attr.count("clear")) ct.has_clear = true, ct.clear = parse_func(k.attr["clear"]);
        if (k.attr.count("preset")) ct.has_preset = true, ct.preset = parse_func(k.attr["preset"]);
        if (k.attr.count("clear_preset_var1")) ct.var1 = k.attr["clear_preset_var1"][0];
      }
      if (k.name == "latch") ct.latch = true;
    }
    LIB[ct.name] = ct;
  }
}

// ---------------------------------------------------------------- Verilog
struct Inst { string type, name; map<string, int> pin; };
struct Circuit {
  vector<string> netname; map<string, int> id; vector<int> up;
  vector<pair<string, int>> in, out;  // bit name, net
  vector<Inst> cells;
  int net(const string &n) { auto it = id.find(n); if (it != id.end()) return it->second; int k = netname.size(); netname.push_back(n); up.push_back(k); id[n] = k; return k; }
  int find(int a) { while (up[a] != a) a = up[a] = up[up[a]]; return a; }
};
struct VParser {
  string t; size_t i = 0; vector<string> tok; size_t p = 0;
  void lex() {
    while (i < t.size()) {
      if (isspace((unsigned char)t[i])) { i++; continue; }
      if (t.compare(i, 2, "//") == 0) { while (i < t.size() && t[i] != '\n') i++; continue; }
      if (t.compare(i, 2, "/*") == 0) { i = t.find("*/", i) + 2; continue; }
      if (t.compare(i, 2, "(*") == 0 && t.compare(i, 3, "(*)") != 0) { i = t.find("*)", i) + 2; continue; }
      if (t[i] == '\\') { size_t j = i; while (!isspace((unsigned char)t[j])) j++; tok.push_back(t.substr(i, j - i)); i = j; continue; }
      if (isalnum((unsigned char)t[i]) || t[i] == '_' || t[i] == '$' || t[i] == '\'') { size_t j = i; while (j < t.size() && (isalnum((unsigned char)t[j]) || t[j] == '_' || t[j] == '$' || t[j] == '\'')) j++; tok.push_back(t.substr(i, j - i)); i = j; continue; }
      tok.push_back(string(1, t[i++]));
    }
  }
  string peek() { return p < tok.size() ? tok[p] : ""; }
  string get() { if (p >= tok.size()) die("verilog: end of file"); return tok[p++]; }
  void want(const string &s) { string g = get(); if (g != s) die("verilog: expected " + s + " got " + g); }
  static string plain(const string &s) { return s[0] == '\\' ? s.substr(1) : s; }
  map<string, pair<int, int>> range;
  pair<int, int> opt_range() { if (peek() != "[") return {-1, -1}; get(); int a = stoi(get()); want(":"); int b = stoi(get()); want("]"); return {a, b}; }
  int ref(Circuit &c) {  // one bit
    string s = get();
    if (s.size() >= 4 && s[1] == '\'') { if (s[0] != '1') die("wide constant"); return c.net(s[3] == '1' ? "1'b1" : "1'b0"); }
    string n = plain(s);
    if (peek() == "[" && s[0] != '\\') { get(); int k = stoi(get()); want("]"); return c.net(n + "[" + to_string(k) + "]"); }
    if (range.count(n) && range[n].first != range[n].second) die("whole vector used as a bit: " + n);
    return c.net(range.count(n) && range[n].first >= 0 ? n + "[" + to_string(range[n].first) + "]" : n);
  }
  void parse(Circuit &c, const string &top) {
    lex();
    want("module"); if (plain(get()) != top) die("first module is not the top");
    want("(");
    string dir; pair<int, int> r{-1, -1};
    c.net("1'b0"); c.net("1'b1");
    auto declare = [&](const string &n) {
      range[n] = r; int lo = min(r.first, r.second), hi = max(r.first, r.second);
      for (int k = lo; k <= hi; k++) { int b = c.net(r.first < 0 ? n : n + "[" + to_string(k) + "]"); string nm = c.netname[b]; if (dir == "input") c.in.push_back({nm, b}); if (dir == "output") c.out.push_back({nm, b}); }
    };
    while (peek() != ")") {
      string s = get();
      if (s == ",") continue;
      if (s == "input" || s == "output" || s == "inout") { if (s == "inout") die("inout"); dir = s; if (peek() == "wire") get(); r = opt_range(); continue; }
      declare(plain(s));
    }
    get(); want(";");
    while (peek() != "endmodule") {
      string s = get();
      if (s == "wire") { r = opt_range(); dir = ""; while (peek() != ";") { string n = get(); if (n != ",") range[plain(n)] = r; } get(); continue; }
      if (s == "assign") { int a = ref(c); want("="); int b = ref(c); want(";"); c.up[c.find(a)] = c.find(b); continue; }
      Inst x; x.type = plain(s); x.name = plain(get()); want("(");
      while (peek() != ")") { if (peek() == ",") { get(); continue; } want("."); string pin = plain(get()); want("("); if (peek() != ")") x.pin[pin] = ref(c); want(")"); }
      get(); want(";"); c.cells.push_back(x);
    }
  }
};

// ---------------------------------------------------------------- three-valued logic, 64 cases at a time
struct V { u64 p, n; };  // may be 1, may be 0
static const V V0{0, ~0ull}, V1{~0ull, 0}, VM{~0ull, ~0ull};
static inline V Not(V a) { return {a.n, a.p}; }
static inline V And(V a, V b) { return {a.p & b.p, a.n | b.n}; }
static inline V Or(V a, V b) { return {a.p | b.p, a.n & b.n}; }
static inline V Xor(V a, V b) { return Or(And(a, Not(b)), And(Not(a), b)); }
static inline V Mux(V s, V x, V y) { return Or(And(s, x), And(Not(s), y)); }
template <class F> static V ev(const Func &f, int i, F &&var) {
  const Node &n = f.e[i];
  switch (n.op) {
    case 'c': return n.a ? V1 : V0;
    case 'v': return var(n.v);
    case '!': return Not(ev(f, n.a, var));
    case '&': return And(ev(f, n.a, var), ev(f, n.b, var));
    case '|': return Or(ev(f, n.a, var), ev(f, n.b, var));
    case '^': return Xor(ev(f, n.a, var), ev(f, n.b, var));
  }
  die("op");
}

struct Model {
  Circuit c; vector<int> regs; vector<int> regof;  // regof[cell] = index or -1
  vector<int> order; vector<int> drv;              // drv[net] = cell or -1
  vector<int> in_nets; vector<string> in_names; int clk = -1, rst = -1; bool two = false, async = false;
  vector<int> edge;                 // per register: 0 rising, 1 falling
  vector<set<int>> clkpath;         // per register: cells of its clock path
  int n() { return regs.size(); }
  const CellType &ty(int k) { return LIB.at(c.cells[k].type); }
  void build(const string &reset) {
    for (auto &x : c.cells) { if (!LIB.count(x.type)) die("unknown cell " + x.type); for (auto &p : x.pin) p.second = c.find(p.second); }
    for (auto &x : c.in) x.second = c.find(x.second);
    for (auto &x : c.out) x.second = c.find(x.second);
    drv.assign(c.netname.size(), -1);
    regof.assign(c.cells.size(), -1);
    for (size_t k = 0; k < c.cells.size(); k++) {
      auto &t = ty(k); if (t.latch) die("latch");
      for (auto &p : c.cells[k].pin) { if (!t.dir.count(p.first)) die("no pin " + p.first + " in " + t.name); if (t.dir.at(p.first) == 'o') { if (drv[p.second] >= 0) die("two drivers on " + c.netname[p.second]); drv[p.second] = k; } }
      if (t.ff) { bool vis = false; for (auto &p : c.cells[k].pin) vis |= t.dir.at(p.first) == 'o'; if (vis) { regof[k] = regs.size(); regs.push_back(k); } }
    }
    // clocks
    set<int> roots; set<int> es;
    for (int k : regs) {
      const Func &f = ty(k).clk; int r = f.root; int inv = 0; while (f.e[r].op == '!') { inv ^= 1; r = f.e[r].a; } if (f.e[r].op != 'v') die("clock expression");
      if (!c.cells[k].pin.count(f.e[r].v)) die("clock pin open");
      int b = c.cells[k].pin.at(f.e[r].v); set<int> path;
      while (drv[b] >= 0) {
        int w = drv[b]; path.insert(w); auto &wt = ty(w); if (wt.ff) die("clock from a register"); string op; for (auto &p : c.cells[w].pin) if (p.second == b && wt.dir.at(p.first) == 'o') op = p.first;
        const Func &g = wt.fn.at(op); set<int> from; for (auto &e : g.e) if (e.op == 'v') from.insert(c.cells[w].pin.at(e.v));
        V low = ev(g, g.root, [](const string &) { return V0; }), high = ev(g, g.root, [](const string &) { return V1; });
        if (from.size() != 1 || low.p == high.p) die("gated clock");  // all its inputs are the same net, and the output follows it or its inverse
        inv ^= low.p & 1; b = *from.begin();
      }
      roots.insert(b); edge.push_back(inv); es.insert(inv); clkpath.push_back(path);
    }
    if (roots.size() > 1) die("several clocks");
    if (roots.size()) clk = *roots.begin();
    two = es.size() > 1;
    for (int k : regs) async |= ty(k).has_clear || ty(k).has_preset;
    // order
    vector<int> st(c.cells.size(), 0);
    function<void(int)> visit = [&](int k) {
      if (st[k] == 2) return; if (st[k] == 1) die("loop"); st[k] = 1;
      auto &t = ty(k); set<string> need;
      auto vars = [&](const Func &f) { for (auto &e : f.e) if (e.op == 'v') need.insert(e.v); };
      if (t.ff) { if (t.has_clear) vars(t.clear); if (t.has_preset) vars(t.preset); }
      for (auto &p : c.cells[k].pin) if (t.dir.at(p.first) == 'o') vars(t.fn.at(p.first));
      for (auto &v : need) if (t.dir.count(v)) { if (!c.cells[k].pin.count(v)) die("open input"); int b = c.cells[k].pin.at(v); if (drv[b] >= 0) visit(drv[b]); }
      st[k] = 2; order.push_back(k);
    };
    for (size_t k = 0; k < c.cells.size(); k++) visit(k);
    set<int> used; for (auto &x : c.cells) for (auto &p : x.pin) used.insert(p.second); for (auto &x : c.out) used.insert(x.second);
    // the clock as data: is it read by something that is not a clock pin or a clock buffer?
    bool clk_data = false;
    set<int> ck; for (auto &s : clkpath) ck.insert(s.begin(), s.end());
    for (size_t k = 0; k < c.cells.size(); k++) for (auto &p : c.cells[k].pin) if (p.second == clk && ty(k).dir.at(p.first) == 'i' && !ck.count(k)) { bool isck = false; if (ty(k).ff) for (auto &e : ty(k).clk.e) if (e.op == 'v' && e.v == p.first) isck = true; if (!isck) clk_data = true; }
    for (auto &x : c.out) if (x.second == clk) clk_data = true;
    for (int k : ck) for (auto &p : c.cells[k].pin) if (ty(k).dir.at(p.first) == 'o') for (size_t j = 0; j < c.cells.size(); j++) for (auto &q : c.cells[j].pin) if (q.second == p.second && ty(j).dir.at(q.first) == 'i' && !ck.count(j)) { bool isck = false; if (ty(j).ff) for (auto &e : ty(j).clk.e) if (e.op == 'v' && e.v == q.first) isck = true; if (!isck) clk_data = true; }
    for (int k : ck) for (auto &p : c.cells[k].pin) if (ty(k).dir.at(p.first) == 'o') for (auto &x : c.out) if (x.second == p.second) clk_data = true;
    for (auto &x : c.in) {
      if (x.first == reset) rst = in_nets.size();
      else if (x.second == clk && !clk_data) continue;
      else if (!used.count(x.second)) continue;
      in_nets.push_back(x.second); in_names.push_back(x.first);
    }
    for (auto &x : c.cells) for (auto &p : x.pin) if (LIB.at(x.type).dir.at(p.first) == 'i' && p.second > 1 && c.netname[p.second] != "1'b0" && c.netname[p.second] != "1'b1" && drv[p.second] < 0) { bool isin = false; for (auto &y : c.in) isin |= y.second == p.second; if (!isin) die("net without driver " + c.netname[p.second]); }
    for (auto &x : c.out) if (drv[x.second] < 0 && c.netname[x.second] != "1'b0" && c.netname[x.second] != "1'b1") { bool isin = false; for (auto &y : c.in) isin |= y.second == x.second; if (!isin) die("output without driver " + x.first); }
  }
  // One evaluation of 64 cases. free: cells whose outputs are given by `forced` (a value for each output pin).
  struct Res { vector<V> net; vector<V> next, vis; };
  template <class FO> void eval(const vector<V> &in, const vector<V> &st, const vector<char> &isfree, FO &&forced, Res &r) {
    r.net.assign(c.netname.size(), VM); r.net[c.find(c.id.at("1'b0"))] = V0; r.net[c.find(c.id.at("1'b1"))] = V1;
    r.next.assign(n(), VM); r.vis.assign(n(), VM);
    for (size_t k = 0; k < in.size(); k++) r.net[in_nets[k]] = in[k];
    for (int k : order) {
      auto &t = ty(k); auto &x = c.cells[k];
      if (isfree[k]) { for (auto &p : x.pin) if (t.dir.at(p.first) == 'o') r.net[p.second] = forced(k, p.first); continue; }
      auto pin = [&](const string &v) -> V { auto it = x.pin.find(v); if (it == x.pin.end()) die("open pin " + v + " of " + x.name); return r.net[it->second]; };
      if (t.ff) {
        V q = regof[k] >= 0 ? st[regof[k]] : VM;
        q = asyn(t, pin, q);
        if (regof[k] >= 0) r.vis[regof[k]] = q;
        auto var = [&](const string &v) -> V { return v == t.iq ? q : v == t.iqn ? Not(q) : pin(v); };
        for (auto &p : x.pin) if (t.dir.at(p.first) == 'o') r.net[p.second] = ev(t.fn.at(p.first), t.fn.at(p.first).root, var);
      } else for (auto &p : x.pin) if (t.dir.at(p.first) == 'o') r.net[p.second] = ev(t.fn.at(p.first), t.fn.at(p.first).root, pin);
    }
    for (int j = 0; j < n(); j++) {
      int k = regs[j]; if (isfree[k]) continue;
      auto &t = ty(k); auto &x = c.cells[k];
      auto pin = [&](const string &v) -> V { auto it = x.pin.find(v); if (it == x.pin.end()) die("open pin " + v + " of " + x.name); return r.net[it->second]; };
      V q = r.vis[j]; auto var = [&](const string &v) -> V { return v == t.iq ? q : v == t.iqn ? Not(q) : pin(v); };
      r.next[j] = asyn(t, pin, ev(t.next, t.next.root, var));
    }
  }
  template <class P> static V asyn(const CellType &t, P &&pin, V q) {
    V cl = t.has_clear ? ev(t.clear, t.clear.root, pin) : V0, pr = t.has_preset ? ev(t.preset, t.preset.root, pin) : V0;
    if (!t.has_clear && !t.has_preset) return q;
    if (t.has_clear && t.has_preset && t.var1 == 'H') return Mux(pr, V1, Mux(cl, V0, q));
    if (t.has_clear && t.has_preset) return Mux(cl, V0, Mux(pr, V1, q));
    return t.has_clear ? Mux(cl, V0, q) : Mux(pr, V1, q);
  }
};

static u64 PAT[6] = {0xaaaaaaaaaaaaaaaaull, 0xccccccccccccccccull, 0xf0f0f0f0f0f0f0f0ull, 0xff00ff00ff00ff00ull, 0xffff0000ffff0000ull, 0xffffffff00000000ull};
static V bitvar(int j, u64 base) { u64 w = j < 6 ? PAT[j] : (base >> j & 1) ? ~0ull : 0; return {w, ~w}; }

struct Table {  // indexed by state | input << nbits
  int nst, nin; vector<u32> o1, o0, e1, e0, v1, v0;  // outputs, next state at an edge (all registers as if they had the edge), visible state
};

struct Claims { map<string, vector<string>> parts; vector<string> part_order; map<string, set<string>> cm, c1, cb, cn, cx, s1, sm; map<string, vector<string>> healed; set<string> heal_once; vector<string> ckok, cellok; vector<string> must; vector<pair<int, vector<string>>> rel; vector<pair<string, int>> assume; string id, file, top, reset; int rval = 0; bool has_heal = false; };

static vector<string> split(const string &s) { vector<string> r; stringstream ss(s); string w; while (ss >> w) r.push_back(w); return r; }

static long long STAT_pairs = 0;

static void run(Claims &q, ostream &os) {
  Model m; { ifstream f(q.file); if (!f) die("cannot open " + q.file); stringstream ss; ss << f.rdbuf(); VParser p; p.t = ss.str(); p.parse(m.c, q.top); }
  m.build(q.reset);
  int n = m.n(), k = m.in_nets.size(), no = m.c.out.size();
  if (n > 14 || k > 8 || no > 30) die("too big: " + to_string(n) + " registers " + to_string(k) + " inputs");
  map<string, int> cellid; for (size_t j = 0; j < m.c.cells.size(); j++) cellid[m.c.cells[j].name] = j;
  auto table = [&](const vector<int> &bits, const vector<char> &isfree, const vector<pair<int, string>> &extra) {  // bits: registers with a state
    Table t; t.nst = bits.size(); t.nin = k + extra.size(); u64 N = 1ull << (t.nst + t.nin); if (t.nst + t.nin > 26) die("table too big");
    u64 M = max<u64>(N, 64); for (auto *v : {&t.o1, &t.o0, &t.e1, &t.e0, &t.v1, &t.v0}) v->assign(M, 0);
    Model::Res r; vector<V> in(k), st(n, VM); map<pair<int, string>, int> xt; for (size_t j = 0; j < extra.size(); j++) xt[extra[j]] = j;
    for (u64 b = 0; b < N; b += 64) {
      for (size_t j = 0; j < bits.size(); j++) st[bits[j]] = bitvar(j, b);
      for (int j = 0; j < k; j++) in[j] = bitvar(t.nst + j, b);
      m.eval(in, st, isfree, [&](int c, const string &p) -> V { auto it = xt.find({c, p}); return it == xt.end() ? VM : bitvar(t.nst + k + it->second, b); }, r);
      for (int j = 0; j < no; j++) { V v = r.net[m.c.out[j].second]; for (int z = 0; z < 64; z++) { t.o1[b + z] |= (v.p >> z & 1) << j; t.o0[b + z] |= (v.n >> z & 1) << j; } }
      for (size_t j = 0; j < bits.size(); j++) { V v = r.next[bits[j]], w = r.vis[bits[j]]; for (int z = 0; z < 64; z++) { t.e1[b + z] |= (v.p >> z & 1) << j; t.e0[b + z] |= (v.n >> z & 1) << j; t.v1[b + z] |= (w.p >> z & 1) << j; t.v0[b + z] |= (w.n >> z & 1) << j; } }
    }
    return t;
  };
  vector<int> all(n); iota(all.begin(), all.end(), 0);
  vector<char> nofree(m.c.cells.size(), 0);
  Table H = table(all, nofree, {});
  u32 fullo = (1u << no) - 1, S = 1u << n, I = 1u << k; 
  for (u64 z = 0; z < (u64)S * I; z++) if (H.o1[z] & H.o0[z] || H.e1[z] & H.e0[z]) die("healthy copy is moving");
  u32 fall = 0; for (int j = 0; j < n; j++) if (m.edge[j]) fall |= 1u << j;
  int phases = m.two ? 2 : 1;
  // assumption: state bits that the healthy copy always holds
  u32 am = 0, av = 0; for (auto &a : q.assume) { int j = m.regof.at(cellid.at(a.first)); am |= 1u << j; if (a.second) av |= 1u << j; }
  auto good = [&](u32 h) { return (h & am) == av; };
  // which registers take the edge in phase ph (0: rising comes, 1: falling comes)
  auto mask_of = [&](int ph) -> u32 { return phases == 1 ? S - 1 : ph ? fall : (S - 1) & ~fall; };
  auto hnext = [&](u32 h, u32 i, u32 mk) -> u32 { u64 z = h | (u64)i << n; return (H.e1[z] & mk) | (H.v1[z] & ~mk); };
  u32 ract = 0, rmask = 0; if (m.rst >= 0) { rmask = 1u << m.rst; ract = q.rval ? rmask : 0; }
  // healthy states after reset
  vector<char> A(2 * S, 0);
  auto closure0 = [&](vector<char> &X, bool held) {  // in reset, inputs that change between two edges. held: the assumption holds already
    if (!m.async) return;
    vector<u32> todo; for (u32 z = 0; z < 2 * S; z++) if (X[z]) todo.push_back(z);
    while (todo.size()) { u32 z = todo.back(); todo.pop_back(); u32 h = z & (S - 1), ph = z >> n; for (u32 i = 0; i < I; i++) { if ((i & rmask) != ract) continue; u32 g = hnext(h, i, 0); if ((!held || good(g)) && !X[g | ph << n]) { X[g | ph << n] = 1; todo.push_back(g | ph << n); } } }
  };
  if (q.reset.size()) {
    if (m.rst < 0) die("no reset input");
    for (u32 h = 0; h < S; h++) for (int ph = 0; ph < phases; ph++) A[h | ph << n] = 1;
    for (int t = 0; t < 10 * phases; t++) {
      closure0(A, false); vector<char> B(2 * S, 0);
      for (u32 z = 0; z < 2 * S; z++) if (A[z]) { u32 h = z & (S - 1), ph = z >> n; for (u32 i = 0; i < I; i++) if ((i & rmask) == ract) { u32 g = hnext(h, i, mask_of(ph)); B[g | (phases == 2 ? ph ^ 1 : 0) << n] = 1; } }
      A = B;
    }
    for (u32 z = 0; z < 2 * S; z++) if (!good(z & (S - 1))) A[z] = 0;  // the assumption holds from the last edge of the reset on
  } else die("a reset is needed");
  vector<char> A00 = A;  // right after that edge
  closure0(A, true);
  vector<char> A0 = A;  // when the reset ends
  // everything the healthy chip can reach
  { vector<u32> todo; for (u32 z = 0; z < 2 * S; z++) if (A[z]) todo.push_back(z);
    while (todo.size()) { u32 z = todo.back(); todo.pop_back(); u32 h = z & (S - 1), ph = z >> n; for (u32 i = 0; i < I; i++) for (int e = 0; e < (m.async ? 2 : 1); e++) { u32 g = hnext(h, i, e ? 0 : mask_of(ph)); u32 w = g | (e ? ph : phases == 2 ? ph ^ 1 : 0) << n; if (good(g) && !A[w]) { A[w] = 1; todo.push_back(w); } } } }
  int reach = 0; for (u32 z = 0; z < 2 * S; z++) reach += A[z];
  for (auto &r : q.rel) { u32 mk = 0; for (auto &s : r.second) mk |= 1u << m.regof.at(cellid.at(s)); for (u32 z = 0; z < 2 * S; z++) if (A[z] && (__builtin_popcount(z & (S - 1) & mk) & 1) != r.first) { os << "BAD relation " << q.id << " :"; for (auto &s : r.second) os << " " << s; os << " = " << r.first << " is false in state " << (z & (S - 1)) << "\n"; break; } }
  os << "ok " << q.id << " n=" << n << " k=" << k << " outs=" << no << " healthy=" << reach << " two=" << m.two << " async=" << m.async;
  if (!reach) { os << " EMPTY\n"; return; }
  os << "\n";
  // one wrong edge in a clock cell, or one wrong value in a shared cell, that lasts one step. After that, both copies are the same circuit
  u32 wanted = fullo; if (q.must.size()) { wanted = 0; for (int j = 0; j < no; j++) for (auto &x : q.must) if (m.c.out[j].first == x || m.c.out[j].first.substr(0, m.c.out[j].first.find('[')) == x) wanted |= 1u << j; }
  for (int kind = 0; kind < 2; kind++) for (auto &cn : kind ? q.cellok : q.ckok) {
    int c0 = cellid.at(cn); vector<char> isfree(m.c.cells.size(), 0); vector<pair<int, string>> pins;
    if (!kind) {  // the cell, what follows it in the clock tree, and the registers behind
      for (int j = 0; j < n; j++) if (m.clkpath[j].count(c0)) {
        isfree[m.regs[j]] = 1;
        // cells between c0 and the register: those of the path whose own path to the root goes through c0
        for (int w : m.clkpath[j]) { int z = w; for (;;) { if (z == c0) { isfree[w] = 1; break; } int b = -1; for (auto &p : m.c.cells[z].pin) if (m.ty(z).dir.at(p.first) == 'i') b = p.second; if (b < 0 || m.drv[b] < 0) break; z = m.drv[b]; } }
      }
    } else { isfree[c0] = 1; for (auto &p : m.c.cells[c0].pin) if (m.ty(c0).dir.at(p.first) == 'o') pins.push_back({c0, p.first}); }
    // in the second kind the register itself, if it is one, stores what it should: only its pins are wrong
    vector<int> bits; for (int j = 0; j < n; j++) if (!isfree[m.regs[j]]) bits.push_back(j);
    if (kind && m.regof[c0] >= 0) { continue; }
    int nb = bits.size(); u32 F = 1u << nb, X = 1u << pins.size(); Table T = table(bits, isfree, pins);
    u32 gm = 0; for (int j = 0; j < n; j++) if (isfree[m.regs[j]]) gm |= 1u << j;
    auto lift = [&](u32 f) { u32 r = 0; for (int j = 0; j < nb; j++) r |= (f >> j & 1) << bits[j]; return r; };
    auto proj = [&](u32 h) { u32 r = 0; for (int j = 0; j < nb; j++) r |= (h >> bits[j] & 1) << j; return r; };
    if (2 * n > 26) die("too many pairs");
    vector<char> seen((u64)phases << (2 * n), 0); vector<u64> todo; u32 wrong = 0; bool first_cycle = false;
    auto push = [&](u32 ph, u32 h, u32 f) { u64 z = (u64)ph << (2 * n) | (u64)h << n | f; if (!seen[z]) { seen[z] = 1; if (h != f) todo.push_back(z); } };
    for (u32 z = 0; z < 2 * S; z++) if (A[z]) { u32 h = z & (S - 1), ph = z >> n, f = proj(h);
      for (u32 i = 0; i < I; i++) for (u32 x = 0; x < X; x++) { u64 y = f | (u64)i << nb | (u64)x << (nb + k); u32 w = ((T.o1[y] & T.o0[y]) | (T.o1[y] ^ H.o1[h | (u64)i << n])) & wanted; wrong |= w; if (w) first_cycle = true;
        u32 mk = mask_of(ph), g = hnext(h, i, mk); if (!good(g)) continue; u32 pm = proj(mk), np = phases == 2 ? ph ^ 1 : 0;
        u32 m1 = (T.e1[y] & pm) | (T.v1[y] & ~pm), m0 = (T.e0[y] & pm) | (T.v0[y] & ~pm), base = m1 & ~m0, amb = m1 & m0, s2 = amb;
        for (;;) { u32 b = lift(base | s2), e = gm; for (;;) { push(np, g, b | e); if (!e) break; e = (e - 1) & gm; } if (!s2) break; s2 = (s2 - 1) & amb; } } }
    u32 w1 = 0;
    if (!kind && phases == 2) {  // a missing pulse is two edges: what waits for the second one may keep anything too
      vector<u64> second = todo;
      for (u32 z = 0; z < 2 * S; z++) if (A[z]) { u64 w = (u64)(z >> n) << (2 * n) | (u64)(z & (S - 1)) << n | (z & (S - 1)); if (seen[w]) second.push_back(w); }
      vector<char> seen1((u64)phases << (2 * n), 0); vector<u64> t1;
      auto push1 = [&](u32 ph, u32 h, u32 f) { u64 z = (u64)ph << (2 * n) | (u64)h << n | f; if (!seen1[z]) { seen1[z] = 1; if (h != f) t1.push_back(z); } };
      for (u64 z : second) { u32 f = z & (S - 1), h = z >> n & (S - 1), ph = z >> (2 * n); u32 mk = mask_of(ph), gx = gm & mk; for (u32 i = 0; i < I; i++) { u32 g = hnext(h, i, mk); if (!good(g)) continue; u32 b = hnext(f, i, mk) & ~gx; for (u32 e = gx;;) { push1(ph ^ 1, g, b | e); if (!e) break; e = (e - 1) & gx; } } }
      while (t1.size()) { u64 z = t1.back(); t1.pop_back(); u32 f = z & (S - 1), h = z >> n & (S - 1), ph = z >> (2 * n); for (u32 i = 0; i < I; i++) { w1 |= (H.o1[f | (u64)i << n] ^ H.o1[h | (u64)i << n]) & wanted; u32 mk = mask_of(ph), g = hnext(h, i, mk); if (good(g)) push1(ph ^ 1, g, hnext(f, i, mk)); } }
    }
    while (todo.size()) { u64 z = todo.back(); todo.pop_back(); u32 f = z & (S - 1), h = z >> n & (S - 1), ph = z >> (2 * n);
      for (u32 i = 0; i < I; i++) { wrong |= (H.o1[f | (u64)i << n] ^ H.o1[h | (u64)i << n]) & wanted; for (int e = 0; e < (m.async ? 2 : 1); e++) { u32 mk = e ? 0 : mask_of(ph), g = hnext(h, i, mk); if (good(g)) push(e ? ph : phases == 2 ? ph ^ 1 : 0, g, hnext(f, i, mk)); } } }
      if (w1 & ~wrong) { u32 ww = w1; os << "PULSE " << q.id << " " << q.file << " cell " << cn << " outputs"; for (int j = 0; j < no; j++) if (ww >> j & 1) os << " " << m.c.out[j].first; os << "\n"; }
    os << "count " << (kind ? "cell" : "clock") << (wrong ? "BAD" : "ok") << "\n";
    if (wrong) { os << (kind ? "UNSOUND_CELL " : "UNSOUND_CLOCK ") << q.id << " " << q.file << " cell " << cn << (first_cycle ? " (same cycle)" : " (later)") << " outputs"; for (int j = 0; j < no; j++) if (wrong >> j & 1) os << " " << m.c.out[j].first; os << "\n"; }
  }
  for (auto &pn : q.part_order) {
    vector<char> isfree(m.c.cells.size(), 0);
    for (auto &s : q.parts[pn]) { auto it = cellid.find(s); if (it == cellid.end()) continue; isfree[it->second] = 1; }
    vector<char> tagged = isfree;
    for (int j = 0; j < n; j++) for (int w : m.clkpath[j]) if (tagged[w]) isfree[m.regs[j]] = 1;  // its clock comes through the lost part
    vector<int> bits; for (int j = 0; j < n; j++) if (!isfree[m.regs[j]]) bits.push_back(j);
    int nb = bits.size(); u32 F = 1u << nb;
    auto proj = [&](u32 h) { u32 r = 0; for (int j = 0; j < nb; j++) r |= (h >> bits[j] & 1) << j; return r; };
    u32 fl = proj(fall); auto fmask = [&](int ph) -> u32 { return phases == 1 ? F - 1 : ph ? fl : (F - 1) & ~fl; };
    auto idx = [&](u32 ph, u32 h, u32 f) { return ((u64)ph << (n + nb)) | (u64)h << nb | f; };
    // boundary of the lost part: outputs seen by someone outside
    vector<pair<int, string>> edgepins;
    for (size_t c = 0; c < m.c.cells.size(); c++) if (isfree[c]) for (auto &p : m.c.cells[c].pin) if (m.ty(c).dir.at(p.first) == 'o') {
      bool seen = false; for (size_t d = 0; d < m.c.cells.size(); d++) if (!isfree[d]) for (auto &r : m.c.cells[d].pin) if (r.second == p.second && m.ty(d).dir.at(r.first) == 'i') seen = true;
      for (auto &o : m.c.out) if (o.second == p.second) seen = true;
      if (seen) edgepins.push_back({(int)c, p.first});
    }
    Table T = table(bits, isfree, {});
    auto search = [&](bool moving, set<u64> *keep_pairs) -> u32 {
      Table U; int nx = 0; const Table *t = &T;
      if (!moving) { nx = edgepins.size(); if (nb + k + nx > 24) return 0x80000000u; U = table(bits, isfree, edgepins); t = &U; }
      u64 N = (u64)phases << (n + nb); if (N > (1ull << 30)) die("too many pairs");
      vector<char> seen(N, 0); vector<u64> todo; u32 wrong = 0;
      auto push = [&](u64 z) { if (!seen[z]) { seen[z] = 1; todo.push_back(z); } };
      auto succ = [&](u32 h, u32 f, u32 i, int ph, int e, auto &&cb) {  // e = 1: no clock edge
        u32 g = hnext(h, i, e ? 0 : mask_of(ph)); if (!good(g)) return;
        u32 mk = e ? 0 : fmask(ph); u32 np = e ? ph : phases == 2 ? ph ^ 1 : 0;
        for (u32 x = 0; x < (1u << nx); x++) {
          u64 z = f | (u64)i << nb | (u64)x << (nb + k); u32 m1 = (t->e1[z] & mk) | (t->v1[z] & ~mk), m0 = (t->e0[z] & mk) | (t->v0[z] & ~mk);
          u32 base = m1 & ~m0, amb = m1 & m0; u32 s = amb; for (;;) { cb(idx(np, g, base | s)); if (!s) break; s = (s - 1) & amb; }
        }
      };
      for (u32 z = 0; z < 2 * S; z++) if (A0[z]) push(idx(z >> n, z & (S - 1), proj(z & (S - 1))));
      // the loss can begin at any later moment too: from every healthy state
      for (u32 z = 0; z < 2 * S; z++) if (A[z]) push(idx(z >> n, z & (S - 1), proj(z & (S - 1))));
      while (todo.size()) {
        u64 z = todo.back(); todo.pop_back(); STAT_pairs++;
        u32 f = z & (F - 1), h = z >> nb & (S - 1), ph = z >> (n + nb);
        for (u32 i = 0; i < I; i++) {
          u32 oh = H.o1[h | (u64)i << n];
          for (u32 x = 0; x < (1u << nx); x++) { u64 y = f | (u64)i << nb | (u64)x << (nb + k); wrong |= (t->o1[y] & t->o0[y]) | (t->o1[y] ^ oh); }
          for (int e = 0; e < (m.async ? 2 : 1); e++) succ(h, f, i, ph, e, push);
        }
      }
      if (keep_pairs) for (u64 z = 0; z < N; z++) if (seen[z]) keep_pairs->insert(z);
      return wrong & fullo;
    };
    // Lost since the power came on: the damaged chip goes through the reset on its own, from any state. Afterwards, is there a healthy chip that has just left the
    // reset and that shows the same on those outputs for ever, whatever the lost part does? 0: always, 1: no, 2: too big to see
    auto power_on = [&](u32 claim) -> int {
      u64 N = (u64)phases << (n + nb); if (N > (1ull << 22)) return 2;
      auto alone = [&](u32 f, u32 i, int ph, int e, auto &&cb) {
        u64 z = f | (u64)i << nb; u32 mk = e ? 0 : fmask(ph), m1 = (T.e1[z] & mk) | (T.v1[z] & ~mk), m0 = (T.e0[z] & mk) | (T.v0[z] & ~mk), base = m1 & ~m0, amb = m1 & m0, np = e ? ph : phases == 2 ? ph ^ 1 : 0;
        for (u32 x = amb;;) { cb(np << nb | base | x); if (!x) break; x = (x - 1) & amb; } };
      vector<char> F0((u64)phases << nb, 1);
      u32 pa = proj(am), pv = proj(av); auto fits = [&](u32 z) { return ((z ^ pv) & pa) == 0; };
      for (int s = 0; s < 10 * phases; s++) {
        if (m.async) { vector<u32> go; for (u32 z = 0; z < F0.size(); z++) if (F0[z]) go.push_back(z);
          while (go.size()) { u32 z = go.back(); go.pop_back(); for (u32 i = 0; i < I; i++) if ((i & rmask) == ract) alone(z & (F - 1), i, z >> nb, 1, [&](u32 w) { if (!F0[w]) { F0[w] = 1; go.push_back(w); } }); } }
        vector<char> nxt(F0.size(), 0);
        for (u32 z = 0; z < F0.size(); z++) if (F0[z]) for (u32 i = 0; i < I; i++) if ((i & rmask) == ract) alone(z & (F - 1), i, z >> nb, 0, [&](u32 w) { nxt[w] = 1; });
        F0 = nxt;
      }
      // from here on the two chips see the same inputs, and only those with which the healthy one meets the assumption
      for (u32 z = 0; z < F0.size(); z++) if (!fits(z)) F0[z] = 0;
      vector<char> st(N, 0); vector<u64> list;  // 1: reached, 2: from there, some output can differ
      auto push = [&](u64 z) { if (!st[z]) { st[z] = 1; list.push_back(z); } };
      auto both = [&](u64 z, auto &&cb) { u32 f = z & (F - 1), h = z >> nb & (S - 1), ph = z >> (n + nb);
        for (u32 i = 0; i < I; i++) for (int e = 0; e < (m.async ? 2 : 1); e++) { u32 g = hnext(h, i, e ? 0 : mask_of(ph)); if (good(g)) alone(f, i, ph, e, [&](u32 w) { cb(idx(w >> nb, g, w & (F - 1))); }); } };
      for (u32 z = 0; z < F0.size(); z++) if (F0[z]) for (u32 h = 0; h < S; h++) if (A00[h | (z >> nb) << n]) push(idx(z >> nb, h, z & (F - 1)));
      for (size_t j = 0; j < list.size(); j++) { u64 z = list[j]; both(z, push);
        for (u32 i = 0; i < I; i++) { u64 y = (z & (F - 1)) | (u64)i << nb; if (((T.o1[y] & T.o0[y]) | (T.o1[y] ^ H.o1[(z >> nb & (S - 1)) | (u64)i << n])) & claim) st[z] = 2; } }
      for (bool more = true; more;) { more = false; for (size_t j = list.size(); j-- > 0;) if (st[list[j]] == 1) { bool b = false; both(list[j], [&](u64 w) { b |= st[w] == 2; }); if (b) st[list[j]] = 2, more = true; } }
      for (u32 z = 0; z < F0.size(); z++) if (F0[z]) { bool some = false; for (u32 h = 0; h < S && !some; h++) some = A00[h | (z >> nb) << n] && st[idx(z >> nb, h, z & (F - 1))] == 1; if (!some) return 1; }
      return 0;
    };
    // The registers that sampled something in motion may stay so for ever: each one is then 0, 1 or moving, and there is only one next state for each input.
    // 0: those outputs never change, 1: some of them can, 2: too big to see
    auto never_settle = [&](u32 claim) -> int {
      unordered_set<u64> was; vector<u64> go;
      auto push = [&](u32 ph, u32 h, u32 f, u32 x) { u64 z = (u64)ph << (n + 2 * nb) | (u64)h << 2 * nb | (u64)f << nb | x; if (was.insert(z).second) go.push_back(z); };
      for (u32 z = 0; z < 2 * S; z++) if (A[z] || A0[z]) push(z >> n, z & (S - 1), proj(z & (S - 1)), 0);
      Model::Res r; vector<V> in(k), st(n, VM);
      while (go.size()) {
        if (was.size() > 40000) return 2;
        u64 z = go.back(); go.pop_back(); u32 x = z & (F - 1), f = z >> nb & (F - 1), h = z >> 2 * nb & (S - 1), ph = z >> (n + 2 * nb);
        for (int j = 0; j < nb; j++) st[bits[j]] = x >> j & 1 ? VM : f >> j & 1 ? V1 : V0;
        for (u32 b = 0; b < I; b += 64) {
          for (int j = 0; j < k; j++) in[j] = bitvar(j, b);
          m.eval(in, st, isfree, [&](int, const string &) { return VM; }, r);
          for (u32 i = b; i < min(I, b + 64); i++) {
            u32 one = 0, zero = 0; for (int j = 0; j < no; j++) { V v = r.net[m.c.out[j].second]; one |= (v.p >> (i - b) & 1) << j; zero |= (v.n >> (i - b) & 1) << j; }
            if (((one & zero) | (one ^ H.o1[h | (u64)i << n])) & claim) return 1;
            for (int e = 0; e < (m.async ? 2 : 1); e++) {
              u32 g = hnext(h, i, e ? 0 : mask_of(ph)), mk = e ? 0 : fmask(ph), nf = 0, nx = 0; if (!good(g)) continue;
              for (int j = 0; j < nb; j++) { V v = mk >> j & 1 ? r.next[bits[j]] : r.vis[bits[j]]; bool p = v.p >> (i - b) & 1, o = v.n >> (i - b) & 1; (p && o ? nx : nf) |= (u32)p << j; }
              push(e ? ph : phases == 2 ? ph ^ 1 : 0, g, nf, nx);
            }
          }
        }
      }
      return 0;
    };
    // Both things at once: lost since the power came on, and what samples it may never decide. The damaged chip goes through the reset on its own, and every register of it
    // is 0, 1 or moving. Afterwards, is there a healthy chip that has just left the reset and that shows the same on those outputs for ever? The answers are the same
    auto never_since_on = [&](u32 claim) -> int {
      Model::Res r; vector<V> in(k), st(n, VM);
      struct Turn { u32 one, zero, f[2], x[2]; };  // the outputs for one input, and what the registers hold after an edge (0) or without it (1)
      auto turn = [&](u32 ph, u32 f, u32 x, auto &&cb) {
        for (int j = 0; j < nb; j++) st[bits[j]] = x >> j & 1 ? VM : f >> j & 1 ? V1 : V0;
        for (u32 b = 0; b < I; b += 64) {
          for (int j = 0; j < k; j++) in[j] = bitvar(j, b);
          m.eval(in, st, isfree, [&](int, const string &) { return VM; }, r);
          for (u32 i = b; i < min(I, b + 64); i++) {
            Turn t{}; int z = i - b;
            for (int j = 0; j < no; j++) { V v = r.net[m.c.out[j].second]; t.one |= (v.p >> z & 1) << j; t.zero |= (v.n >> z & 1) << j; }
            for (int e = 0; e < 2; e++) for (int j = 0; j < nb; j++) { V v = !e && fmask(ph) >> j & 1 ? r.next[bits[j]] : r.vis[bits[j]]; bool p = v.p >> z & 1, o = v.n >> z & 1; (p && o ? t.x : t.f)[e] |= (u32)p << j; }
            cb(i, t);
          }
        }
      };
      auto code = [&](u32 ph, u32 f, u32 x) { return (u64)ph << 2 * nb | (u64)f << nb | x; };
      set<u64> now; for (int ph = 0; ph < phases; ph++) for (u32 f = 0; f < F; f++) now.insert(code(ph, f, 0));
      auto each = [&](u64 z, int e, auto &&cb) { u32 ph = z >> 2 * nb; turn(ph, z >> nb & (F - 1), z & (F - 1), [&](u32 i, const Turn &t) { if ((i & rmask) == ract) cb(code(e ? ph : phases == 2 ? ph ^ 1 : 0, t.f[e], t.x[e])); }); };
      for (int s = 0; s < 10 * phases; s++) {
        if (m.async) { vector<u64> go(now.begin(), now.end()); while (go.size()) { u64 z = go.back(); go.pop_back(); each(z, 1, [&](u64 w) { if (now.insert(w).second) go.push_back(w); }); if (now.size() > 20000) return 2; } }
        set<u64> then; for (u64 z : now) { each(z, 0, [&](u64 w) { then.insert(w); }); if (then.size() > 20000) return 2; }
        now.swap(then);
      }
      u32 pa = proj(am), pv = proj(av);
      unordered_map<u64, int> at; vector<u64> list; vector<vector<int>> before; vector<char> bad;  // (healthy state, damaged state), where it can come from, and if some output differs from there on
      auto place = [&](u32 h, u64 z) { auto it = at.emplace((u64)h << (2 * nb + 1) | z, (int)list.size()); if (it.second) list.push_back(it.first->first), before.emplace_back(), bad.push_back(0); return it.first->second; };
      vector<vector<int>> starts;
      for (u64 z : now) { u32 ph = z >> 2 * nb, f = z >> nb & (F - 1), x = z & (F - 1); if ((f ^ pv) & pa & ~x) continue; starts.emplace_back(); for (u32 h = 0; h < S; h++) if (A00[h | ph << n]) starts.back().push_back(place(h, z)); if (list.size() > 30000) return 2; }
      for (size_t j = 0; j < list.size(); j++) {
        if (list.size() > 30000) return 2;
        u64 y = list[j], z = y & ((2ull << 2 * nb) - 1); u32 h = y >> (2 * nb + 1), ph = z >> 2 * nb;
        turn(ph, z >> nb & (F - 1), z & (F - 1), [&](u32 i, const Turn &t) {
          if (((t.one & t.zero) | (t.one ^ H.o1[h | (u64)i << n])) & claim) bad[j] = 1;
          for (int e = 0; e < (m.async ? 2 : 1); e++) { u32 g = hnext(h, i, e ? 0 : mask_of(ph)); if (good(g)) { int w = place(g, code(e ? ph : phases == 2 ? ph ^ 1 : 0, t.f[e], t.x[e])); before[w].push_back(j); } }
        });
      }
      vector<int> go; for (size_t j = 0; j < list.size(); j++) if (bad[j]) go.push_back(j);
      while (go.size()) { int j = go.back(); go.pop_back(); for (int b : before[j]) if (!bad[b]) bad[b] = 1, go.push_back(b); }
      for (auto &s : starts) { bool some = false; for (int j : s) some |= !bad[j]; if (!some) return 1; }
      return 0;
    };
    if (q.cx.count(pn)) { u32 c = 0; for (int j = 0; j < no; j++) if (q.cx[pn].count(m.c.out[j].first)) c |= 1u << j; int w = never_since_on(c); os << (w == 1 ? "UNSOUND_NEVERON " + q.id + " " + q.file + " part " + pn : string(w ? "count neveronbig" : "count neveronok")) << "\n"; }
    if (q.cn.count(pn)) { u32 c = 0; for (int j = 0; j < no; j++) if (q.cn[pn].count(m.c.out[j].first)) c |= 1u << j; int w = never_settle(c); os << (w == 1 ? "UNSOUND_NEVER " + q.id + " " + q.file + " part " + pn : string(w ? "count neverbig" : "count neverok")) << "\n"; }
    if (q.cb.count(pn)) { u32 c = 0; for (int j = 0; j < no; j++) if (q.cb[pn].count(m.c.out[j].first)) c |= 1u << j; int w = power_on(c); os << (w == 1 ? "UNSOUND_ON " + q.id + " " + q.file + " part " + pn : string(w ? "count onbig" : "count onok")) << "\n"; }
    set<u64> pairs; bool heal = q.healed.count(pn), h1 = q.heal_once.count(pn);
    u32 wm = search(true, heal && !h1 ? &pairs : nullptr), w1 = search(false, heal && h1 ? &pairs : nullptr);
    auto list = [&](u32 w) { if (w & 0x80000000u) return string("?"); string s; for (int j = 0; j < no; j++) if (w >> j & 1) s += (s.size() ? "," : "") + m.c.out[j].first; return s.size() ? s : string("-"); };
    os << "part " << q.id << " " << pn << " wrongM " << list(wm) << " wrong1 " << list(w1) << "\n";
    for (int j = 0; j < no; j++) {
      const string &o = m.c.out[j].first;
      bool cm = q.cm[pn].count(o), c1 = q.c1[pn].count(o), s1 = q.s1[pn].count(o), sm = q.sm[pn].count(o);
      if (cm && (wm >> j & 1)) os << "UNSOUND_M " << q.id << " " << q.file << " part " << pn << " output " << o << "\n";
      if (!(w1 & 0x80000000u)) {
        if (c1 && (w1 >> j & 1)) os << "UNSOUND_1 " << q.id << " " << q.file << " part " << pn << " output " << o << "\n";
        if (s1 && !(w1 >> j & 1)) os << "FALSE_SEEN_1 " << q.id << " " << q.file << " part " << pn << " output " << o << "\n";
        if (!c1 && !cm && !(w1 >> j & 1)) os << "INCOMPLETE_1 " << q.id << " part " << pn << " output " << o << "\n";
      }
      if (sm && !(wm >> j & 1)) os << "FALSE_SEEN_M " << q.id << " " << q.file << " part " << pn << " output " << o << "\n";
      if (!cm && !(wm >> j & 1)) os << "INCOMPLETE_M " << q.id << " part " << pn << " output " << o << "\n";
      os << "count " << (cm ? "cM" : "nM") << ((wm >> j & 1) ? "bad" : "good") << "\n";
    }
    if (heal) {  // registers of the part that the tool says are right again after 3 cycles of a healthy part with garbage
      u32 claim = 0; for (auto &s : q.healed[pn]) claim |= 1u << m.regof.at(cellid.at(s));
      u32 gm = 0; for (int j = 0; j < n; j++) if (isfree[m.regs[j]]) gm |= 1u << j;
      auto lift = [&](u32 f) { u32 r = 0; for (int j = 0; j < nb; j++) r |= (f >> j & 1) << bits[j]; return r; };
      unordered_set<u64> cur; for (u64 z : pairs) { u32 f = z & (F - 1), h = z >> nb & (S - 1), ph = z >> (n + nb); u32 b = lift(f); u32 s = gm; for (;;) { cur.insert((u64)ph << (2 * n) | (u64)h << n | b | s); if (!s) break; s = (s - 1) & gm; } if (cur.size() > 3000000) break; }
      if (cur.size() <= 3000000) {
        for (int s = 0; s < 3 * phases; s++) {
          if (m.async) {  // inputs that come and go before the edge, as many times as they want
            vector<u64> go(cur.begin(), cur.end());
            while (go.size() && cur.size() < 6000000) { u64 z = go.back(); go.pop_back(); u32 b = z & (S - 1), h = z >> n & (S - 1), ph = z >> (2 * n); for (u32 i = 0; i < I; i++) { u32 g = hnext(h, i, 0); if (!good(g)) continue; u64 w = (u64)ph << (2 * n) | (u64)g << n | hnext(b, i, 0); if (cur.insert(w).second) go.push_back(w); } }
          }
          unordered_set<u64> nxt;
          for (u64 z : cur) { u32 b = z & (S - 1), h = z >> n & (S - 1), ph = z >> (2 * n); for (u32 i = 0; i < I; i++) { u32 g = hnext(h, i, mask_of(ph)); if (!good(g)) continue; nxt.insert((u64)(phases == 2 ? ph ^ 1 : 0) << (2 * n) | (u64)g << n | hnext(b, i, mask_of(ph))); } }
          cur.swap(nxt);
        }
        u32 bad = 0; for (u64 z : cur) bad |= ((z ^ z >> n) & (S - 1)) & claim;
        if (bad) { os << "UNSOUND_HEAL " << q.id << " " << q.file << " part " << pn << " registers"; for (int j = 0; j < n; j++) if (bad >> j & 1) os << " " << m.c.cells[m.regs[j]].name; os << "\n"; }
      }
    }
  }
}

int main(int argc, char **argv) {
  int a = 1; for (; a < argc && string(argv[a]) != "--"; a++) read_lib(argv[a]);
  istream *in = &cin; ifstream f; if (a + 1 < argc) { f.open(argv[a + 1]); in = &f; }
  string line; Claims q; long cases = 0, errors = 0;
  while (getline(*in, line)) {
    auto w = split(line); if (w.empty()) continue;
    string c = w[0]; w.erase(w.begin());
    auto tail = [&](size_t k) { return vector<string>(w.begin() + min(k, w.size()), w.end()); };
    if (c == "case") { q = Claims(); q.id = w[0]; }
    else if (c == "file") q.file = w[0]; else if (c == "top") q.top = w[0];
    else if (c == "reset") q.reset = w[0], q.rval = stoi(w[1]);
    else if (c == "assume") q.assume.push_back({w[0], stoi(w[1])});
    else if (c == "part") { q.parts[w[0]] = tail(1); q.part_order.push_back(w[0]); }
    else if (c == "rel") q.rel.push_back({stoi(w[0]), tail(1)});
    else if (c == "claimM") for (auto &s : tail(1)) q.cm[w[0]].insert(s);
    else if (c == "claim1") for (auto &s : tail(1)) q.c1[w[0]].insert(s);
    else if (c == "claimOn") for (auto &s : tail(1)) q.cb[w[0]].insert(s);
    else if (c == "claimNever") for (auto &s : tail(1)) q.cn[w[0]].insert(s);
    else if (c == "claimNeverOn") for (auto &s : tail(1)) q.cx[w[0]].insert(s);
    else if (c == "seen1") for (auto &s : tail(1)) q.s1[w[0]].insert(s);
    else if (c == "seenM") for (auto &s : tail(1)) q.sm[w[0]].insert(s);
    else if (c == "healed") q.healed[w[0]] = tail(1);
    else if (c == "healed1") q.healed[w[0]] = tail(1), q.heal_once.insert(w[0]);
    else if (c == "clockharmless") q.ckok = tail(0);
    else if (c == "cellharmless") q.cellok = tail(0);
    else if (c == "must") q.must = tail(0);
    else if (c == "end") { cases++; ostringstream os; try { run(q, os); cout << os.str(); } catch (exception &e) { errors++; cout << "ERROR " << q.id << " " << e.what() << "\n"; } cout.flush(); }
    else die("line: " + line);
  }
  cout << "cases " << cases << " errors " << errors << " pairs " << STAT_pairs << "\n";
}
