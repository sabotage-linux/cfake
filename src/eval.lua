-- cfake evaluator (Lua 5.2). Implements CMake language on top of repl.* C probes.
-- State: S = { vars (cache), scopes, targets, installs, customs, tests, defines, tc }
local S = {}
local _now = (repl and repl.now) or os.clock
S._prof_t0 = _now()
S._prof_counts = {files_parsed = 0, nodes = 0, globs = 0, reads = 0, execs = 0, cmds = 0, cmds_t = 0, popens = 0, waits = 0, wait_t = 0, gc_t = 0, dc_calls = 0, dc_entries = 0}
local function prof(mark)
  if os.getenv("CFAKE_PROFILE") then io.stderr:write("PROFILE " .. mark .. " t=" .. string.format("%.2f", _now() - S._prof_t0) .. "\n") end
end
local _prof_on = os.getenv("CFAKE_PROFILE") ~= nil
local _kind_n = {}
local _kind_t = {}
-- Exclusive kind time. _prof_stack holds one frame per live
-- do_execute_nodes call: {kind_t0, child_t}. A frame charges its
-- span minus child spans to its own kind at exit. Child spans
-- charge at their own exits. No span charges twice.
local _prof_stack = {}
local _prof_turn = 0
local _ep2_on = _prof_on
local _ep2 = {if_scan=0, if_expand=0, if_cond=0, near_scan=0, expand_tok=0, call_setup=0, file_t=0, list_sub=0}
local _list_sub = {}
local function _list_acc(sub, t0)
  if not _ep2_on or not t0 then return end
  _list_sub[sub] = (_list_sub[sub] or 0) + (_now() - t0)
end
local _ep2_n = {if_scan=0, near_scan=0, call_setup=0, file_t=0}
local function _kind_of(cmd, isfn)
  if cmd == "if" then return "if" end
  if cmd == "foreach" then return "foreach" end
  if cmd == "while" then return "while" end
  if cmd == "block" then return "block" end
  if cmd == "function" or cmd == "macro" then return cmd end
  if isfn then return "userfn" end
  return cmd or "?"
end
local function _prof_dump()
  if not _prof_on then return end
  local ks = {}
  for k in pairs(_kind_n) do ks[#ks+1] = k end
  table.sort(ks, function(a, b) return (_kind_t[b] or 0) < (_kind_t[a] or 0) end)
  local _sum = 0
  for _, k in ipairs(ks) do _sum = _sum + (_kind_t[k] or 0); io.stderr:write("PROFILE kindx " .. k .. " n=" .. tostring(_kind_n[k]) .. " t=" .. string.format("%.2f", _kind_t[k] or 0) .. "\n") end
  io.stderr:write("PROFILE kindx_sum t=" .. string.format("%.2f", _sum) .. "\n")
  for _lk, _lv in pairs(S._list_calls or {}) do io.stderr:write("PROFILE listcnt " .. _lk .. " n=" .. tostring(_lv) .. "\n") end
  for _lk, _lv in pairs(_list_sub) do io.stderr:write("PROFILE listsub " .. _lk .. " t=" .. string.format("%.2f", _lv) .. "\n") end
  if repl.job_maxrun then io.stderr:write("PROFILE jobpool submitted=" .. tostring(repl.job_submitted()) .. " maxrun=" .. tostring(repl.job_maxrun()) .. " limit=" .. tostring(repl.job_limit()) .. "\n") end
  io.stderr:write("PROFILE transpile hit=" .. tostring(S._transpile_stats and S._transpile_stats.hit or 0) .. " miss=" .. tostring(S._transpile_stats and S._transpile_stats.miss or 0) .. " bail=" .. tostring(S._transpile_stats and S._transpile_stats.bail or 0) .. "\n")
  io.stderr:write("PROFILE xtok hit=" .. tostring(S._xtok_stats and S._xtok_stats.hit or 0) .. " miss=" .. tostring(S._xtok_stats and S._xtok_stats.miss or 0) .. "\n")
  io.stderr:write("PROFILE inline cond=" .. tostring(S._inline_stats and S._inline_stats.cond or 0) .. " dispatch=" .. tostring(S._inline_stats and S._inline_stats.dispatch or 0) .. "\n")
  io.stderr:write("PROFILE pkgmemo hit=" .. tostring(S._pkg_stats and S._pkg_stats.hit or 0) .. " miss=" .. tostring(S._pkg_stats and S._pkg_stats.miss or 0) .. "\n")
  for _fk, _fv in pairs(S._file_sub or {}) do io.stderr:write("PROFILE filesub " .. _fk .. " n=" .. tostring(_fv.n) .. " t=" .. string.format("%.2f", _fv.t) .. "\n") end
  if S._tsbail then local _tb = {}; for _k in pairs(S._tsbail) do _tb[#_tb+1] = _k end; table.sort(_tb, function(a, b) return S._tsbail[a] > S._tsbail[b] end); for _ti = 1, math.min(10, #_tb) do io.stderr:write("PROFILE tsbail n=" .. tostring(S._tsbail[_tb[_ti]]) .. " " .. _tb[_ti] .. "\n") end end
  if S._loc_by then local _lb = {}; for _k in pairs(S._loc_by) do _lb[#_lb+1] = _k end; table.sort(_lb, function(a, b) return S._loc_by[a] > S._loc_by[b] end); for _li2 = 1, math.min(20, #_lb) do io.stderr:write("PROFILE locby n=" .. tostring(S._loc_by[_lb[_li2]]) .. " " .. _lb[_li2] .. "\n") end end
  if S._cmd_by then local _cb = {}; for _k in pairs(S._cmd_by) do _cb[#_cb+1] = _k end; table.sort(_cb, function(a, b) return S._cmd_by[a].t > S._cmd_by[b].t end); for _ci2 = 1, math.min(20, #_cb) do io.stderr:write("PROFILE cmdby cmd=" .. _cb[_ci2] .. " n=" .. tostring(S._cmd_by[_cb[_ci2]].n) .. " t=" .. string.format("%.2f", S._cmd_by[_cb[_ci2]].t) .. "\n") end end
  if S._mac_by then local _mb = {}; for _k in pairs(S._mac_by) do _mb[#_mb+1] = _k end; table.sort(_mb, function(a, b) return S._mac_by[a].t > S._mac_by[b].t end); for _mi2 = 1, math.min(25, #_mb) do io.stderr:write("PROFILE macby fn=" .. _mb[_mi2] .. " n=" .. tostring(S._mac_by[_mb[_mi2]].n) .. " t=" .. string.format("%.2f", S._mac_by[_mb[_mi2]].t) .. "\n") end end
  if S._fn_by then local _fb = {}; for _k in pairs(S._fn_by) do _fb[#_fb+1] = _k end; table.sort(_fb, function(a, b) return S._fn_by[a].t > S._fn_by[b].t end); for _fi2 = 1, math.min(60, #_fb) do io.stderr:write("PROFILE fnby fn=" .. _fb[_fi2] .. " n=" .. tostring(S._fn_by[_fb[_fi2]].n) .. " t=" .. string.format("%.2f", S._fn_by[_fb[_fi2]].t) .. " x=" .. string.format("%.2f", S._fn_by[_fb[_fi2]].x or 0) .. "\n") end end
  if S._defer_by then for _fk, _fv in pairs(S._defer_by) do io.stderr:write("PROFILE deferby fn=" .. _fk .. " n=" .. tostring(_fv.n) .. " t=" .. string.format("%.2f", _fv.t) .. "\n") end end
  io.stderr:write("PROFILE drain deferred_t=" .. string.format("%.2f", S._drain_t or 0) .. " deferred_n=" .. tostring(S._drain_n or 0) .. " materialize_t=" .. string.format("%.2f", S._mat_t or 0) .. "\n")
  io.stderr:write("PROFILE splittop t=" .. string.format("%.2f", S._spt_t or 0) .. " n=" .. tostring(S._spt_n or 0) .. " chars=" .. tostring(S._spt_c or 0) .. "\n")
  io.stderr:write("PROFILE xexpand vars_t=" .. string.format("%.2f", _ep2.xvars or 0) .. " genex_t=" .. string.format("%.2f", _ep2.xgenex or 0) .. " gscan_t=" .. string.format("%.2f", _ep2.gscan or 0) .. "\n")
  if S._rp_stats then io.stderr:write("PROFILE realpath calls=" .. S._rp_stats.calls .. " hits=" .. S._rp_stats.hits .. " dirhits=" .. S._rp_stats.dirhits .. " full=" .. S._rp_stats.full .. " sym=" .. S._rp_stats.sym .. "\n") end
  io.stderr:write("PROFILE ep2 if_scan=" .. string.format("%.2f", _ep2.if_scan) .. " n=" .. tostring(_ep2_n.if_scan) .. " if_expand=" .. string.format("%.2f", _ep2.if_expand) .. " if_cond=" .. string.format("%.2f", _ep2.if_cond) .. " near_scan=" .. string.format("%.2f", _ep2.near_scan) .. " n=" .. tostring(_ep2_n.near_scan) .. " expand_tok=" .. string.format("%.2f", _ep2.expand_tok) .. " call_setup=" .. string.format("%.2f", _ep2.call_setup) .. " n=" .. tostring(_ep2_n.call_setup) .. " file_t=" .. string.format("%.2f", _ep2.file_t) .. " n=" .. tostring(_ep2_n.file_t) .. "\n")
end
-- Per-node exclusive accounting. Each command visit pushes
-- {kind, t0, child}. Nested command visits push their own frames.
-- A frame charges span minus child spans at exit. Every span
-- charges exactly once. Sampled ticks inside long leaf handlers
-- charge the delta to the innermost frame kind and add the delta
-- to that frame child total, so no span charges twice.
local function _prof_push(kind)
  if not _ep2_on then return end
  _prof_stack[#_prof_stack+1] = {kind = kind, t0 = _now(), child = 0, last = _now()}
end
local function _prof_pop()
  if not _ep2_on then return end
  local _fr = _prof_stack[#_prof_stack]
  if not _fr then return end
  _prof_stack[#_prof_stack] = nil
  local _nwv = _now()
  local _span = _nwv - _fr.t0
  local _excl = _span - (_fr.child or 0)
  if _excl < 0 then _excl = 0 end
  local _k = _fr.kind or "root"
  _kind_t[_k] = (_kind_t[_k] or 0) + _excl
  local _par = _prof_stack[#_prof_stack]
  if _par then _par.child = (_par.child or 0) + _span end
end
local function _prof_tick()
  if not _ep2_on then return end
  _prof_turn = _prof_turn + 1
  if _prof_turn % 16 ~= 0 then return end
  local _fr = _prof_stack[#_prof_stack]
  if not _fr then return end
  local _nwv = _now()
  local _d = _nwv - (_fr.last or _fr.t0)
  if _d <= 0 then return end
  _kind_t[_fr.kind or "root"] = (_kind_t[_fr.kind or "root"] or 0) + _d
  _fr.child = (_fr.child or 0) + _d
  _fr.last = _nwv
end
local function _prof_acc(name, t0)
  if not _ep2_on or not t0 then return end
  _ep2[name] = (_ep2[name] or 0) + (_now() - t0)
end
local scopes
local function _is_nodes_array(v)
  if type(v) ~= "table" then return false end
  local n1 = rawget(v, 1)
  return type(n1) == "table" and rawget(n1, "cmd") ~= nil and rawget(n1, "args") ~= nil
end
local function deepcopy(v, seen)
  S._prof_counts.dc_calls = S._prof_counts.dc_calls + 1
  if type(v) ~= "table" then return v end
  if rawget(v, "__future") == true then return v end
  if rawget(v, "__rope") == true then return v end
  if _is_nodes_array(v) then return v end
  -- Scope snapshots must never alias a live scope table. Copy the
  -- shell and share leaf values by reference; recurse only into
  -- plain data tables that are not any live scope.
  local _live = nil
  for _si = 1, #scopes do if scopes[_si] == v then _live = true; break end end
  if _live then
    local t = {}
    for k, x in pairs(v) do t[k] = x; S._prof_counts.dc_entries = S._prof_counts.dc_entries + 1 end
    return t
  end
  seen = seen or {}; if seen[v] then return seen[v] end
  local t = {}; seen[v] = t
  for k, x in pairs(v) do t[k] = deepcopy(x, seen); S._prof_counts.dc_entries = S._prof_counts.dc_entries + 1 end
  return t
end
local policy_old
local function list_of(v)
  if v == nil then return {} end
  if type(v) == "userdata" and repl.th_elems then return repl.th_elems(v) end
  if S._is_rope(v) then v = S._rope_flat(v) end
  if type(v) == "table" then return v end
  local s = tostring(v)
  if s == "" then return {} end
  if repl.list_split then return repl.list_split(s) end
  if not s:find(";", 1, true) and not s:find("\001", 1, true) and not s:find("\\;", 1, true) then return {s} end
  -- split on unescaped ';' (a ';' preceded by '\' or stored as \001 is literal)
  local parts = {}
  local cur = {}
  local i = 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == "\\" and s:sub(i + 1, i + 1) == ";" then
      cur[#cur+1] = ";"; i = i + 2
    elseif c == "\001" then
      cur[#cur+1] = ";"; i = i + 1
    elseif c == ";" then
      parts[#parts+1] = table.concat(cur); cur = {}; i = i + 1
    else
      cur[#cur+1] = c; i = i + 1
    end
  end
  parts[#parts+1] = table.concat(cur)
  return parts
end
local function join_list(t)
  if repl.list_join then return repl.list_join(t) end
  -- CMake list string representation: interior semicolons of elements
  -- are escaped as backslash-semicolon. Elements already carrying
  -- the protected byte \001 (literal semicolons from unquoted source
  -- escapes) become backslash-semicolon; a backslash-semicolon pair
  -- already present is kept as the escape marker.
  local out = {}
  for i, x in ipairs(t) do
    local e = tostring(x)
    if not e:find(";", 1, true) and not e:find("\001", 1, true) and not e:find("\\;", 1, true) then out[i] = e
    else
    local res = {}
    local j = 1
    while j <= #e do
      local c = e:sub(j, j)
      if c == "\001" then
        res[#res+1] = "\\;"; j = j + 1
      elseif c == "\\" and e:sub(j + 1, j + 1) == ";" then
        res[#res+1] = "\\;"; j = j + 2
      elseif c == ";" then
        res[#res+1] = "\\;"; j = j + 1
      else
        res[#res+1] = c; j = j + 1
      end
    end
    out[i] = table.concat(res)
    end
  end
  return table.concat(out, ";")
end
local function truthy(v)
  if v == nil then return false end
  if type(v) == "boolean" then return v end
  if type(v) == "number" then return v ~= 0 end
  local s = tostring(v):upper()
  if s == "" or s == "0" or s == "OFF" or s == "NO" or s == "FALSE" or s == "N" or s == "IGNORE" or s == "NOTFOUND" then return false end
  if s:sub(-9) == "-NOTFOUND" then return false end
  return true
end
local classify_source
local compute_target_location
local script_mode_command
S.truthy = truthy
local cache_vars = {}
-- Download policy: OFF by default. The interactive knob is
-- CFAKE_ALLOW_NETWORK: -DCFAKE_ALLOW_NETWORK=ON (cache var) or the
-- CFAKE_ALLOW_NETWORK=1 environment variable turns downloads on.

function repl_download_allowed()
  local v = nil
  -- cache_vars is in scope below; this function is only called after init.
  local ok, cv = pcall(function() return cache_vars end)
  if ok and cv then v = cv["CFAKE_ALLOW_NETWORK"] end
  if v == nil then v = os.getenv("CFAKE_ALLOW_NETWORK") end
  if v == nil or v == "" then return false end
  return truthy(v)
end
S._download_allowed = repl_download_allowed
-- Basic package search knob: CFAKE_FIND_BASIC=ON (cache var via
-- -D or environment variable) skips Find<Pkg> module loading in
-- find_package and in include(Find...). Config mode, pkg-config
-- and link probes stay active.
-- Default OFF keeps module mode.
function repl_find_basic()
  local v = nil
  local ok, cv = pcall(function() return cache_vars end)
  if ok and cv then v = cv["CFAKE_FIND_BASIC"] end
  if v == nil then v = os.getenv("CFAKE_FIND_BASIC") end
  if v == nil or v == "" then return false end
  return truthy(v)
end
S._find_basic = repl_find_basic
S.list_of = list_of
-- scopes: stack of tables; cache is separate global table
scopes = {}
local policy_states = {}
policy_old = function(name)
  local v = policy_states[name]
  if v == "OLD" then return true end
  if v == "NEW" then return false end
  local n = tonumber((tostring(name):gsub("^CMP", ""))) or 0
  local introduced = "3.0"
  if n < 48 then introduced = "2.6"
  elseif n < 100 then introduced = "3.0"
  elseif n < 120 then introduced = "3.12"
  else introduced = "3.21" end
  if name == "CMP0124" then introduced = "3.21" end
  local minv = S._policy_version or S._min_version or "3.10"
  local ia = {introduced:match("^(%d+)%.(%d+)")}
  local ma = {minv:match("^(%d+)%.(%d+)")}
  local iv = (tonumber(ia[1]) or 0) * 1000 + (tonumber(ia[2]) or 0)
  local mv = (tonumber(ma[1]) or 0) * 1000 + (tonumber(ma[2]) or 0)
  return mv < iv
end
-- knobs registry for --list-vars: name -> {type, doc, kind, cond}
-- kind: "option" | "cache" | "dependent" | "define" (-D only) | "builtin"
local file_exists, read_all
local cache_meta = {}
local cache_order = {}
local function cache_note(name, ctype, doc, kind, cond, strings)
  if not name or name == "" then return end
  if not cache_meta[name] then cache_order[#cache_order+1] = name end
  local m = cache_meta[name] or {}
  if ctype and ctype ~= "" then m.type = ctype end
  if doc and doc ~= "" then m.doc = doc end
  if kind then m.kind = kind end
  if cond ~= nil then m.cond = cond end
  if strings ~= nil then m.strings = strings end
  cache_meta[name] = m
end
-- Allowed-values registry for -L: name -> ordered list of accepted strings.
-- Sources, in priority order: set_property(CACHE .. PROPERTY STRINGS ..)
-- (explicit), then comparison harvesting in eval_condition (inferred).
local function cache_note_strings(name, strings, explicit)
  if not name or name == "" or not strings then return end
  if not cache_meta[name] then cache_order[#cache_order+1] = name end
  local m = cache_meta[name] or {}
  if explicit then
    m.strings = strings
    m.strings_explicit = true
  elseif not m.strings_explicit then
    m.strings = m.strings or {}
    local seen = {}
    for _, v in ipairs(m.strings) do seen[v] = true end
    for _, v in ipairs(strings) do
      if not seen[v] then seen[v] = true; m.strings[#m.strings+1] = v end
    end
  end
  cache_meta[name] = m
end
-- Chained scopes. A child scope holds only its own writes. Reads walk
-- the scope stack from the innermost scope outward, then the cache.
-- Writes land in the innermost scope only. Each scope table keeps a
-- parallel _own set of keys written directly in that scope, so pair
-- scans and scope pops list exactly the own writes. The _fn flag marks
-- function scopes for _fn_dir_scope derivation and PARENT_SCOPE routing.
local _UNDEF = {}
local _write_seq = 0
S._mem = {hist = 0, scopes = 0}
S._ever_written = {}
S._mem_report = function(tag)
  if not os.getenv("CFAKE_PROFILE") then return end
  local _live_hist = 0
  local _top = {}
  for _i = 1, #scopes do
    local _h = rawget(scopes[_i], "__cfake_hist")
    if _h then for _k, _e in pairs(_h) do local _n = #_e.s; _live_hist = _live_hist + _n; if _n > 200 then _top[#_top+1] = {_n, _k, _i, type(_e.v[#_e.v])=="string" and #_e.v[#_e.v] or 0, type(_e.v[#_e.v])} end end end
  end
  table.sort(_top, function(a,b) return a[1] > b[1] end)
  local _tops = ""
  for _ti = 1, math.min(8, #_top) do local _t = _top[_ti]; _tops = _tops .. " [" .. tostring(_t[2]) .. "@" .. tostring(_t[3]) .. " n=" .. tostring(_t[1]) .. " len=" .. tostring(_t[4]) .. " ty=" .. tostring(_t[5]) .. "]" end
  local _cn = S._cur_node
  local _cloc = _cn and (tostring(_cn.file) .. ":" .. tostring(_cn.line) .. " " .. tostring(_cn.cmd or _cn.orig or "")) or "-"
  local _heap = collectgarbage("count")
  local _tot = ""
  if _heap > 600000 and S._mem_tables then
    local _T = S._mem_tables
    local _gpn, _gpc, _gp1, _gp2 = 0, 0, "", 0
    if S.global_props then for _k, _v in pairs(S.global_props) do _gpn = _gpn + 1; local _l = type(_v) == "string" and #_v or 0; _gpc = _gpc + _l; if _l > _gp2 then _gp2 = _l; _gp1 = _k end end end
    local _tgn, _tgc, _tgs = 0, 0, 0
    for _tn, _t in pairs(_T.targets) do _tgn = _tgn + 1; if _t.props then for _pk, _pv in pairs(_t.props) do if type(_pv) == "string" then _tgc = _tgc + #_pv end end end; if _t.sources then for _, _sv in ipairs(_t.sources) do _tgs = _tgs + #tostring(_sv) end end end
    local _cvn, _cvc = 0, 0
    for _k, _v in pairs(_T.cache_vars) do _cvn = _cvn + 1; if type(_v) == "string" then _cvc = _cvc + #_v end end
    local _fnn = 0
    for _k in pairs(_T.functions) do _fnn = _fnn + 1 end
    local _trn = 0
    for _k in pairs(_T.transpile) do _trn = _trn + 1 end
    local _xkn = 0
    if S._xtok_cache then for _k in pairs(S._xtok_cache) do _xkn = _xkn + 1 end end
    _tot = " tot_gp=" .. tostring(_gpn) .. "/" .. tostring(_gpc) .. " topgp=" .. tostring(_gp1) .. ":" .. tostring(_gp2) .. " tot_tg=" .. tostring(_tgn) .. "/" .. tostring(_tgc) .. "/" .. tostring(_tgs) .. " tot_cv=" .. tostring(_cvn) .. "/" .. tostring(_cvc) .. " tot_cu=" .. tostring(#_T.customs) .. " tot_ins=" .. tostring(#_T.installs) .. " tot_fn=" .. tostring(_fnn) .. " tot_def=" .. tostring(#_T.deferred_fn()) .. " tot_xtok=" .. tostring(_xkn) .. " tot_tr=" .. tostring(_trn)
  end
  if _write_seq % 500000 == 0 then io.stderr:write("PROFILE spt2 t=" .. string.format("%.2f", S._spt_t or 0) .. " n=" .. tostring(S._spt_n or 0) .. " chars=" .. tostring(S._spt_c or 0) .. " genex_t=" .. string.format("%.2f", _ep2.xgenex or 0) .. "\n") end
  io.stderr:write("PROFILE mem tag=" .. tostring(tag) .. " lua_kb=" .. tostring(_heap) .. " write_seq=" .. tostring(_write_seq) .. " hist_made=" .. tostring(S._mem.hist) .. " live_hist=" .. tostring(_live_hist) .. " scopes_made=" .. tostring(S._mem.scopes) .. " nscopes=" .. tostring(#scopes) .. " cur=" .. _cloc .. " top=" .. _tops .. _tot .. "\n")
end
local function _scope_new(fnflag)
  S._mem.scopes = S._mem.scopes + 1
  return {_own = {}, _fn = false, __cfake_fn_scope = fnflag and true or false, __cfake_entry = _write_seq, __cfake_hist = {}}
end
local function _is_fn_scope(sc)
  return sc ~= nil and rawget(sc, "__cfake_fn_scope") == true
end
local function _is_block_scope(sc)
  return sc ~= nil and rawget(sc, "__cfake_block_scope") == true
end
-- Rope values for string(APPEND/PREPEND) on large variables.
-- A rope is {__rope=true, parts={...}, _flat=nil|string}.
-- _scope_set stores ropes as-is. get_var materializes on read and
-- keeps the node (memo in _flat). APPEND extends parts with no
-- copy of the accumulated text. Any other write replaces the node.
-- deepcopy shares ropes by reference like futures (they are
-- immutable once handed out except through the APPEND handler,
-- which always builds on the CURRENT scope value).
S._is_rope = function(v) return type(v) == "table" and rawget(v, "__rope") == true end
S._rope_flat = function(v)
  if rawget(v, "_flat") ~= nil then return v._flat end
  local _f = table.concat(v.parts, "")
  rawset(v, "_flat", _f)
  return _f
end
S._rope_count_elems = function(str)
  if str == nil or str == "" then return 0 end
  local _, n = tostring(str):gsub(";", "")
  return n + 1
end
S._rope_append_node = function(base, adds)
  local parts = nil
  local simple = true
  local ecount = 0
  local eset = nil
  if S._is_rope(base) then
    parts = base.parts; simple = rawget(base, "_simple") == true
    ecount = rawget(base, "_elem_count") or 0
    eset = rawget(base, "_elem_set")
  elseif base ~= nil and base ~= "" then
    parts = {tostring(base)}
    ecount = S._rope_count_elems(base)
  else parts = {} end
  local node = {__rope = true, parts = parts, _simple = simple and true or false}
  for _, a in ipairs(adds) do
    local av = S._is_rope(a) and S._rope_flat(a) or a
    parts[#parts+1] = av
    if simple then ecount = ecount + S._rope_count_elems(av) end
  end
  node._elem_count = ecount
  node._elem_set = eset
  node._set_len = ecount
  -- Register new elements in the shared set, first index wins.
  -- Only when a set already exists. Lazy build handles the rest.
  -- The separator-only adds (";") contribute no elements because
  -- _rope_count_elems(";") counts 2 slots with no text between;
  -- guard by skipping pure-separator adds: they start with ";"
  -- and contain nothing else.
  if eset ~= nil and simple then
    local idx = (rawget(base, "_set_len") or 0)
    if S._is_rope(base) then idx = rawget(base, "_set_len") or 0 else idx = 0 end
    for _, a in ipairs(adds) do
      local av = S._is_rope(a) and S._rope_flat(a) or tostring(a)
      if av ~= ";" then
        local pos = 1
        while true do
          local semi = av:find(";", pos, true)
          local elem = semi and av:sub(pos, semi - 1) or av:sub(pos)
          idx = idx + 1
          if elem ~= "" and eset[elem] == nil then eset[elem] = idx end
          if not semi then break end
          pos = semi + 1
        end
      end
    end
  end
  return node
end
-- Shared element set for a simple rope. Set values are 1-based
-- element indexes. A node only sees indexes up to its _set_len,
-- so later appends that extend the shared set stay invisible to
-- older nodes held by history snapshots. Returns nil when the
-- rope is not simple (caller falls back to split).
S._rope_ensure_set = function(v)
  if not S._is_rope(v) or rawget(v, "_simple") ~= true then return nil end
  local set = rawget(v, "_elem_set")
  if set ~= nil then return set end
  set = {}
  local idx = 0
  local at_start = true
  for _, part in ipairs(v.parts) do
    local p = tostring(part)
    if p == "" then
      if at_start then idx = idx + 1; if set[""] == nil then set[""] = idx end end
    elseif p:find(";", 1, true) then
      local pos = 1
      while true do
        local semi = p:find(";", pos, true)
        local elem = semi and p:sub(pos, semi - 1) or p:sub(pos)
        idx = idx + 1
        if set[elem] == nil then set[elem] = idx end
        if not semi then break end
        pos = semi + 1
      end
      at_start = p:sub(-1) == ";"
    else
      if at_start then idx = idx + 1; if set[p] == nil then set[p] = idx end end
      at_start = false
    end
  end
  rawset(v, "_elem_set", set)
  return set
end
S._rope_contains = function(v, needle)
  local set = S._rope_ensure_set(v)
  if set == nil then return nil end
  local at = set[needle]
  if at == nil then return false end
  return at <= (rawget(v, "_set_len") or rawget(v, "_elem_count") or 0)
end

-- TH list helpers. TH values are userdata (cfake.thlist). Lua side
-- promotes large flat lists on write and clones before mutation
-- when the value may be shared (scope history, parent copies).
S._th_threshold = tonumber(os.getenv("CFAKE_TH_THRESHOLD") or "") or 16
S._th_is = function(v) return type(v) == "userdata" end
S._th_maybe = function(v)
  local _thr = S._th_threshold or 16
  if _thr <= 0 then return v end
  if type(v) ~= "string" then return v end
  if not repl.th_new then return v end
  if v == "" then return v end
  if #v < _thr - 1 then return v end
  -- capped count: promotion needs _thr-1 separators; stop early
  local _need = _thr - 1
  if _thr == 1 then _need = 1 end
  local _cnt = 0
  local _pos = 1
  while _cnt < _need do
    local _hit = v:find(";", _pos, true)
    if not _hit then break end
    _cnt = _cnt + 1
    _pos = _hit + 1
  end
  if _cnt < _need then return v end
  local ud = repl.th_new(v)
  if ud == nil then return v end
  if S._th_fresh then S._th_fresh[ud] = true end
  return ud
end
S._th_flat = function(v)
  if S._th_is(v) and repl.th_flat then return repl.th_flat(v) end
  if S._is_rope(v) then return S._rope_flat(v) end
  return v
end
S._th_plain = function(v)
  local f = S._th_flat(v)
  if f == nil then return "" end
  return tostring(f)
end
-- Clone gate for in-place mutation. Returns a writable TH or nil.
-- Clone when value is not owned solely by current var write:
--  - value lives in an outer scope (not own to current scope), or
--  - scope history for var in current scope holds older entries
--    with this same userdata, or
--  - userdata was written through PARENT_SCOPE alias: callers pass
--    own=false in that case by resolving target scope first.
-- Lua list handlers resolve the raw value plus its scope index and
-- pass own=true only when _scope_has_own(scope,name) and hist holds
-- exactly one live entry for it (checked cheaply: last hist value
-- is ud and entry length small is NOT reliable). Conservative v1:
-- clone unless own flag says the current scope owns it AND the
-- entry was created by a TH mutation in this activation. Globals
-- S._th_fresh[ud]=true mark clones/new THs owned by writer.
S._th_fresh = setmetatable({}, {__mode = "k"})
S._th_owned_clone = function(v, own)
  if not S._th_is(v) then return v end
  if own and S._th_fresh[v] then return v end
  if not repl.th_clone then return v end
  local c = repl.th_clone(v)
  if c == nil then return v end
  S._th_fresh[c] = true
  return c
end
S._th_mark_fresh = function(v)
  if S._th_is(v) then S._th_fresh[v] = true end
  return v
end

S._hist_append_c = repl.hist_append
S._resolve_name_c = repl.resolve_name
-- Cached REALPATH resolution. Full-path cache first. Misses fall to
-- a per-directory cache: realpath(dir) once, then one lstat on the
-- final component. The fast form applies only when the path has
-- no dot components and the final component is not a symlink.
S._rp_stats = S._rp_stats or {calls = 0, hits = 0, dirhits = 0, full = 0, sym = 0}
S._realpath_cached = function(abs)
  if _ep2_on then S._rp_stats.calls = S._rp_stats.calls + 1 end
  S._realpath_cache = S._realpath_cache or {}
  local hit = S._realpath_cache[abs]
  if hit ~= nil then if _ep2_on then S._rp_stats.hits = S._rp_stats.hits + 1 end; return hit end
  if abs:sub(1, 1) == "/" then
    local dir = abs:match("^(.*)/[^/]*$") or "/"
    local base = abs:match("[^/]*$")
    if dir ~= "" and base ~= "" and base ~= "." and base ~= ".." then
      S._realpath_dcache = S._realpath_dcache or {}
      local rd = S._realpath_dcache[dir]
      if rd == nil and repl.realpath then
        rd = repl.realpath(dir)
        if rd ~= nil then S._realpath_dcache[dir] = rd end
      end
      if rd ~= nil and repl.is_symlink and _ep2_on then S._rp_stats.sym = S._rp_stats.sym + 1 end
      if rd ~= nil and repl.is_symlink and not repl.is_symlink(abs) then
        if _ep2_on then S._rp_stats.dirhits = S._rp_stats.dirhits + 1 end
        local res = rd == "/" and ("/" .. base) or (rd .. "/" .. base)
        S._realpath_cache[abs] = res
        return res
      end
    end
  end
  local r = nil
  if _ep2_on then S._rp_stats.full = S._rp_stats.full + 1 end
  if repl.realpath then r = repl.realpath(abs) end
  if r ~= nil then S._realpath_cache[abs] = r end
  return r
end
local function _scope_set(sc, name, value)
  if type(value) == "string" and S._th_maybe then value = S._th_maybe(value) end
  _write_seq = _write_seq + 1
  if _write_seq % 50000 == 0 then S._mem_report("seq" .. tostring(_write_seq)) end
  if _ep2_on and _write_seq % 997 == 0 then local _cn2 = S._cur_node; if _cn2 then local _lk = tostring(_cn2.file) .. ":" .. tostring(_cn2.line) .. " " .. tostring(_cn2.cmd or ""); S._loc_by = S._loc_by or {}; S._loc_by[_lk] = (S._loc_by[_lk] or 0) + 1 end end
  sc[name] = value
  sc._own[name] = true
  S._ever_written[name] = true
  local _h = sc.__cfake_hist
  if _h then
    local _e = rawget(_h, name)
    if _e == nil then
      rawset(_h, name, {s = {_write_seq}, v = {value}})
      S._mem.hist = S._mem.hist + 1
      return
    end
    local _es = _e.s; local _ev = _e.v
    _es[#_es+1] = _write_seq; _ev[#_ev+1] = value; local _newlen = #_es
    S._mem.hist = S._mem.hist + 1
    if _newlen == 65 then
      local _ls = _e.s[65]; local _lv = _e.v[65]
      local _keep2 = false
      for _si = #scopes, 1, -1 do if scopes[_si] == sc then if _si < #scopes and (scopes[_si+1].__cfake_entry or 0) < _e.s[64] then _keep2 = true end break end end
      if _keep2 then local _ps = _e.s[64]; local _pv = _e.v[64]; _e.s = {_ps, _ls}; _e.v = {_pv, _lv} else _e.s = {_ls}; _e.v = {_lv} end
    end
  end
end
local function _scope_has_own(sc, name)
  return rawget(sc._own, name) ~= nil
end
S._msnap_lazy = function(sc, name)
  if _scope_has_own(sc, name) then return {had = true, val = sc[name], own = true} end
  local _lv, _lok = S._lazy_argv(name)
  if _lok then return {had = true, val = _lv, own = false} end
  return {had = false, val = nil, own = false}
end
-- Truncate hist entries for name in sc with seq > seq0. Restore shell
-- field and _own flag from the surviving last entry. Used at macro
-- exit for lazy-saved ARGV* keys: explicit writes made inside the
-- macro must vanish without leaving an _UNDEF shadow, or nested
-- function reads resolve the stale explicit value before lazy.
S._hist_truncate = function(sc, name, seq0)
  local _h = sc.__cfake_hist
  if _h == nil then return end
  local _e = rawget(_h, name)
  if _e == nil then return end
  while #_e.s > 0 and _e.s[#_e.s] > seq0 do _e.s[#_e.s] = nil; _e.v[#_e.v] = nil end
  if #_e.s == 0 then rawset(_h, name, nil); sc[name] = nil; sc._own[name] = nil
  else local _lv = _e.v[#_e.v]; if _lv == _UNDEF then sc[name] = nil; sc._own[name] = nil else sc[name] = _lv; sc._own[name] = true end end
end
S._is_argv_name = function(name)
  return name == "ARGC" or name == "ARGV" or name == "ARGN" or name:match("^ARGV%d+$") ~= nil
end

local function _scope_del(sc, name)
  _write_seq = _write_seq + 1
  sc[name] = nil
  sc._own[name] = nil
  local _h = sc.__cfake_hist
  if _h then
    local _e = rawget(_h, name)
    if _e == nil then _e = {s = {}, v = {}}; rawset(_h, name, _e) end
    if S._hist_append_c then S._hist_append_c(_e, _write_seq, _UNDEF)
    else _e.s[#_e.s+1] = _write_seq; _e.v[#_e.v+1] = _UNDEF end
    S._mem.hist = S._mem.hist + 1
    if #_e.s == 128 then local _ns = {_e.s[#_e.s]}; local _nv = {_e.v[#_e.v]}; _e.s = _ns; _e.v = _nv end
  end
end
local function _read_at(sc, name, cutoff)
  local _h = sc.__cfake_hist
  if _h == nil then
    local _v = sc[name]
    return _v, _v ~= nil
  end
  local _e = rawget(_h, name)
  if _e == nil then return nil, false end
  local _ss = _e.s
  local _lo, _hi = 1, #_ss
  local _ans = nil
  while _lo <= _hi do
    local _mid = math.floor((_lo + _hi) / 2)
    if _ss[_mid] <= cutoff then _ans = _mid; _lo = _mid + 1 else _hi = _mid - 1 end
  end
  if _ans == nil then return nil, false end
  return _e.v[_ans], true
end
local function _resolve_name(name)
  if S._resolve_name_c then
    local _v, _i, _p = S._resolve_name_c(scopes, name)
    return _v, _i, _p
  end
  local _next_cut = math.huge
  for _i = #scopes, 1, -1 do
    local _v, _present = _read_at(scopes[_i], name, _next_cut)
    if _present then return _v, _i, true end
    if _is_fn_scope(scopes[_i]) then _next_cut = scopes[_i].__cfake_entry or 0 end
  end
  return nil, nil, false
end
local function _scope_write_index()
  -- PARENT_SCOPE targets the next enclosing variable scope frame.
  -- Directory, function and block scopes are all frames: when a
  -- function calls add_subdirectory, the child directory scope's
  -- parent is that function scope, so PARENT_SCOPE from the child
  -- must land there. Macro calls push no frame and therefore target
  -- the caller scope's parent naturally.
  local top = #scopes
  if top <= 1 then return 1 end
  return top - 1
end
-- Directory scope index for the current function frame. Walk from
-- the innermost scope outward and return the first non-function
-- scope below the innermost function scope. A function called at
-- directory top level writes to that directory scope. A function
-- called from another function writes to the caller function scope,
-- which is the scope directly below the innermost function scope.
local function _fn_dir_index()
  local _seen_fn = false
  for _i = #scopes, 1, -1 do
    local _sc = scopes[_i]
    if _sc._fn or _is_fn_scope(_sc) then
      _seen_fn = true
    elseif _seen_fn then
      return _i
    end
  end
  return 1
end
local function _scope_lookup(name)
  local _v, _idx, _present = _resolve_name(name)
  if _present then return _v, _idx end
  return nil, nil
end
local function _scope_visible(name)
  local _v, _idx, _present = _resolve_name(name)
  if _present then
    if _v == _UNDEF then return nil end
    if S._is_rope(_v) then return S._rope_flat(_v) end
    if type(_v) == "userdata" and repl.th_flat then return repl.th_flat(_v) end
    return _v
  end
  local _cv2 = cache_vars[name]
  if S._is_rope(_cv2) then return S._rope_flat(_cv2) end
  if type(_cv2) == "userdata" and repl.th_flat then return repl.th_flat(_cv2) end
  return _cv2
end
local function knob_note_compare(varname, value)
  -- Record an inferred allowed value from a comparison such as
  -- if(VAR STREQUAL "Release") or if(VAR MATCHES "^Debug$").
  -- Only for knob-like names (not probe results, not paths).
  if not varname or varname == "" or varname:find("[/\\]") then return end
  if not value or value == "" then return end
  if value:find("[%s;]") then return end
  if value:find("^%d+$") then return end
  cache_note_strings(varname, { value }, false)
end
local function cur_scope() return scopes[#scopes] end
local _is_future, _materialize_future, _queue_future
local eval_condition
-- Lazy ARGV values: function/macro entry stores the args array in
-- the scope field _argv instead of writing ARGC/ARGV/ARGVn/ARGN
-- through _scope_set. Reads walk outward to the first scope with
-- _argv (or a function scope, which stops the walk).
S._lazy_argv = function(name)
  local _n = nil
  if name == "ARGC" or name == "ARGV" or name == "ARGN" then _n = name
  elseif name:match("^ARGV%d+$") then _n = name end
  if _n == nil then return nil, false end
  for _si = #scopes, 1, -1 do
    local _sc = scopes[_si]
    local _av = rawget(_sc, "_argv")
    if _av ~= nil then
      if _n == "ARGC" then return tostring(#_av), true end
      if _n == "ARGV" then return table.concat(_av, ";"), true end
      if _n == "ARGN" then
        local _np = rawget(_sc, "_argc_params") or 0
        local _rest = {}
        for _k = _np + 1, #_av do _rest[#_rest+1] = _av[_k] end
        return table.concat(_rest, ";"), true
      end
      local _idx2 = tonumber(_n:sub(5))
      return _av[_idx2 + 1] or "", true
    end
    if _is_fn_scope(_sc) then return nil, false end
  end
  return nil, false
end
local function get_var(name)
  if name == nil or name == "" then return nil end
  local _v, _idx, _present = _resolve_name(name)
  if _present then
    if _v == _UNDEF then
      if S._is_argv_name(name) then local _lv2, _lok2 = S._lazy_argv(name); if _lok2 then return _lv2 end end
      -- _UNDEF marks a local unset. Reads fall through to the cache
      -- entry only (oracle: set(VAR ${empty}) reveals the -D cache
      -- value; outer normal variables stay shadowed by the unset).
      local _cv9 = cache_vars[name]
      if _cv9 ~= nil then
        if _is_future(_cv9) then local _mv9 = _materialize_future(_cv9); cache_vars[name] = _mv9; return _mv9 end
        if S._is_rope(_cv9) then return S._rope_flat(_cv9) end
        if type(_cv9) == "userdata" and repl.th_flat then return repl.th_flat(_cv9) end
        return _cv9
      end
      return nil
    end
    if _is_future(_v) then local mv = _materialize_future(_v); _scope_set(scopes[_idx], name, mv); return mv end
    if type(_v) == "table" and rawget(_v, "__rope") == true then return S._rope_flat(_v) end
    if type(_v) == "userdata" and repl.th_flat then return repl.th_flat(_v) end
    return _v
  end
  do local _lv, _lok = S._lazy_argv(name); if _lok then return _lv end end
  local cv = cache_vars[name]
  if _is_future(cv) then local mv = _materialize_future(cv); cache_vars[name] = mv; return mv end
  if S._is_rope(cv) then return S._rope_flat(cv) end
  if type(cv) == "userdata" and repl.th_flat then return repl.th_flat(cv) end
  return cv
end
local function set_var(name, value, parent)
  if name == nil or name == "" then return end
  if parent then
    -- PARENT_SCOPE writes the scope below the innermost function
    -- scope. Record the directory scope index at function entry in
    -- S._fn_dir_scope; the write targets one below that index.
    -- Directory scopes pushed by add_subdirectory after the function
    -- entry sit above the function scope and must not receive the
    -- write. A macro body has no scope of its own, so a function
    -- called from a macro body writes into the macro caller scope:
    -- the recorded index already excludes macro frames because the
    -- entry index is captured before the macro depth increment.
    local idx = _scope_write_index()
    _scope_set(scopes[idx], name, value)
  else
    _scope_set(cur_scope(), name, value)
  end
end
local function is_defined(name)
  if name == nil or name == "" then return false end
  local _ds = tostring(name)
  local _dc = _ds:match("^CACHE{(.*)}$")
  if _dc then return cache_vars[_dc] ~= nil end
  local _de = _ds:match("^ENV{(.*)}$")
  if _de then
    if S._env_overrides and S._env_overrides[_de] ~= nil then return S._env_overrides[_de] ~= false end
    return os.getenv(_de) ~= nil
  end
  local _v, _idx, _present = _resolve_name(name)
  if _present then
    if _v ~= _UNDEF then return true end
    if not S._is_argv_name(name) then return false end
  end
  local _lv, _lok = S._lazy_argv(name)
  if _lok then return true end
  return cache_vars[name] ~= nil
end
-- Deferred probe results. check_* queues its probe and stores a future
-- table {__future=true, job=ud, kind=..., var=...} in the result variable.
-- The first get_var/expand read materializes it (write-through), so later
-- reads see a plain string. deepcopy must NOT clone futures: a cloned
-- future would wait twice on the same job userdata. deepcopy checks the
-- __future flag and shares the table by reference instead.
_is_future = function(v)
  return type(v) == "table" and rawget(v, "__future") == true
end
_materialize_future = function(v)
  if not _is_future(v) then return v end
  if rawget(v, "__future_done") then return rawget(v, "__value") end
  local _wt0 = _now()
  local out, rc, _err = repl.job_wait(v.job)
  S._prof_counts.waits = S._prof_counts.waits + 1; S._prof_counts.wait_t = S._prof_counts.wait_t + (_now() - _wt0)
  local val = ""
  if v.kind == "bool" then val = (rc == 0) and "1" or ""
  elseif v.kind == "pkg" then
    if rc == 0 and out and out:match("%S") then val = out else val = nil end
  elseif v.kind == "chain2" then
    local _job2 = v.job2
    local _o2, _rc2 = nil, -1
    if _job2 ~= nil then _o2, _rc2 = repl.job_wait(_job2) end
    if rc == 0 then val = "1" else val = (_rc2 == 0) and "1" or "" end
  elseif v.kind == "exec" then val = out or ""
  else val = (rc == 0) and "1" or "" end
  rawset(v, "__future_done", true)
  rawset(v, "__value", val)
  if v.var ~= nil and v.var ~= "" then cache_vars[v.var] = val end
  if v.outvar ~= nil and v.outvar ~= "" and v.kind == "bool" then
    local _cap = ""
    if type(out) == "string" then _cap = _cap .. out end
    if type(_err) == "string" then _cap = _cap .. _err end
    set_var(tostring(v.outvar), _cap)
    if #scopes > 1 then _scope_set(scopes[_scope_write_index()], tostring(v.outvar), _cap) end
  end
  -- Drop job references at once. The userdata holds the only
  -- strong path to the C Job struct, so this lets the GC step
  -- free it now instead of at state teardown. Done after every
  -- wait so chain2 keeps both jobs alive until both complete.
  rawset(v, "job", nil)
  rawset(v, "job2", nil)
  return val
end
_queue_future = function(job, kind, varname)
  return {__future = true, job = job, kind = kind or "bool", var = varname}
end
-- C-side helpers: async submit wrappers returning futures, or sync fallback
-- when async bindings are unavailable (old binary).
S._probe_stats = {sync = 0, async = 0, wait = 0, pkg_sync = 0, pkg_async = 0, memo = 0}
local function _async_enabled()
  return repl.probe_compile_async ~= nil and repl.job_wait ~= nil
end
-- targets
local alias_map = {}
local targets = {} -- name -> {type, sources{}, link_libs{}, includes{}, defines_pc{}, defines_pub{}, opts_pc{}, opts_pub{}, linkopts{}, props{}, dir_src, dir_bin, alias_of, imported_loc}
local scoped_targets = {}
S._imported_scoped = S._imported_scoped or {}
-- Directory ancestry follows the add_subdirectory parent chain, not just
-- physical source-path prefixes: an out-of-tree project directory (lld
-- under llvm) is a CMake child of top-level llvm, so imported targets
-- created in llvm are visible there. Keep lexical path parents too.
S._dir_parents = S._dir_parents or {}
S._dir_ancestors = function(src)
  local out, seen = {}, {}
  local function add(x)
    if x == nil or x == "" or seen[x] then return end
    seen[x] = true
    out[#out + 1] = x
    local ps = S._dir_parents[x]
    if ps then for p in pairs(ps) do add(p) end end
    local pp = x:match("^(.*)/[^/]+$")
    if pp and pp ~= "" then add(pp) end
  end
  add(src)
  return out, seen
end
S._resolve_imported_scoped = function(r, from_dir)
  local m = S._imported_scoped[r]
  if not m or not from_dir then return r end
  local anc = S._dir_ancestors(from_dir)
  for _, d in ipairs(anc) do
    local st = m[d]
    if st then return st._imported_key end
  end
  return r
end
local function target_visible_from(name, from_dir)
  local r = name
  local seen = {}
  while alias_map[r] and not seen[r] do seen[r] = true; r = alias_map[r] end
  local t = targets[r]
  if t then
    if not t.imported or t.imported_global then return true end
    local dirs = S._imported_dirs and S._imported_dirs[r]
    if not dirs and t.dir_src then dirs = {[t.dir_src] = true} end
    if dirs and from_dir then
      local _, anc = S._dir_ancestors(from_dir)
      for d in pairs(dirs) do if anc[d] then return true end end
    end
    local sm = S._imported_scoped[r]
    if sm and from_dir then
      local anc = S._dir_ancestors(from_dir)
      for _, dd in ipairs(anc) do if sm[dd] then return true end end
    end
  end
  if alias_map[name] then return true end
  local key = from_dir .. "|" .. name
  if scoped_targets[key] then return true end
  return false
end
local function target_redefinable_from(name, from_dir)
  -- A global-tree target created in an ancestor directory blocks a
  -- same-name creation in a descendant, so Qt module targets cannot
  -- divide by directory. A same-name target created in a sibling
  -- subtree stays redefinable from another sibling subtree, because
  -- that sibling never sees the first copy. The scoped duplicate
  -- path covers Find-module guards in sibling subdirectories.
  local _gt = targets[name]
  if _gt and _gt.dir_src then
    if from_dir == _gt.dir_src then return false end
    if from_dir:sub(1, #_gt.dir_src + 1) == _gt.dir_src .. "/" then return false end
    if _gt.dir_src:sub(1, #from_dir + 1) == from_dir .. "/" then return false end
    return true
  end
  if _gt then return false end
  return false
end
local target_order = {}
S._resolve_target_base = function(name)
  local seen = {}
  while target_alias(name) and not seen[name] do seen[name] = true; name = alias_map[name] end
  return name
end
local function resolve_target(name)
  local r = S._resolve_target_base(name)
  local d = S._resolve_dir or (S._cur_dir_fn and S._cur_dir_fn() and S._cur_dir_fn().src)
  return S._resolve_imported_scoped(r, d)
end
S._resolve_target_for_dir = function(name, dir)
  local r = S._resolve_target_base(name)
  return S._resolve_imported_scoped(r, dir)
end
function target_alias(name) return alias_map[name] end
local function get_target(name)
  local r = resolve_target(name)
  local t = targets[r]
  if not t then lua_error_target(name) end
  return t
end
function lua_error_target(name) error("cfake: target not found: " .. tostring(name), 3) end
local function append_unique(list, items)
  local seen = {}; for _, x in ipairs(list) do seen[x] = true end
  for _, x in ipairs(items) do if not seen[x] then list[#list+1] = x; seen[x] = true end end
end
-- directories
local dir_stack = {} -- {src=, bin=}
local do_execute_nodes
local deferred_calls = {}
local function run_deferred_calls_for_dir(drec)
  local _dr_t0 = _ep2_on and _now() or 0
  if not drec then return end
  local due = {}
  local rest = {}
  for _, e in ipairs(deferred_calls) do
    if e.dir.src == drec.src then due[#due+1] = e else rest[#rest+1] = e end
  end
  deferred_calls = rest
  for _, e in ipairs(due) do
    local _de_t0 = _ep2_on and _now() or 0
    io.stderr:write("PROFILE deferstart fn=" .. tostring(e.fn and (e.fn.name or type(e.fn))) .. " dir=" .. tostring(e.dir.src) .. " args=" .. table.concat(e.args or {}, ",") .. " lua_kb=" .. tostring(collectgarbage("count")) .. " seq=" .. tostring(_write_seq) .. " ns=" .. tostring(#scopes) .. "\n")
    local saved_nscopes = #scopes
    if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE defer run2 dir=" .. tostring(e.dir.src) .. " fn=" .. tostring(e.fn and (e.fn.name or type(e.fn))) .. "\n") end
    dir_stack[#dir_stack+1] = e.dir
    -- The deferred call runs after the directory body. Its PARENT_SCOPE
    -- writes must land in the live directory scope. e.scope IS that live
    -- scope (stored by reference at registration). Snapshot its own
    -- writes so the pop restores the pre-call state.
    local _snap_own = {}
    for _k in pairs(e.scope._own) do _snap_own[_k] = e.scope[_k] end
    scopes[#scopes+1] = e.scope
    if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACEDEFER dir=" .. tostring(e.dir.src) .. " scope_cur=" .. tostring(scopes[#scopes]["CMAKE_CURRENT_SOURCE_DIR"]) .. " reg_cur=" .. tostring(e.scope["CMAKE_CURRENT_SOURCE_DIR"]) .. " reg_listdir=" .. tostring(e.scope["CMAKE_CURRENT_LIST_DIR"]) .. " scope_listdir=" .. tostring(scopes[#scopes]["CMAKE_CURRENT_LIST_DIR"]) .. " top_before=" .. tostring(dir_stack[#dir_stack-1] and dir_stack[#dir_stack-1].src) .. " ndir=" .. tostring(#dir_stack) .. " nscopes=" .. tostring(#scopes) .. "\n") end
    local _ok, _res = pcall(function()
      local f = e.fn
      if type(f) == "table" then
        if not (f.transpiled and f.body) then
        for _idx4, _pn4 in ipairs(f.params or {}) do _scope_set(scopes[#scopes], _pn4, e.args[_idx4]) end
        scopes[#scopes]._argv = e.args; scopes[#scopes]._argc_params = #(f.params or {})
        end
        if f.is_macro then
          local _mf = {}
          for _idx4, _pn4 in ipairs(f.params or {}) do _mf[_pn4] = e.args[_idx4] end
          S._macro_bindings = S._macro_bindings or {}
          S._macro_bindings[#S._macro_bindings+1] = _mf
          S._macro_depth = (S._macro_depth or 0) + 1
          local _rok, _rres
          if f.transpiled and f.body then _rok, _rres = pcall(f.body, e.args, nil) else _rok, _rres = pcall(do_execute_nodes, f.nodes, f.lo, f.hi) end
          S._macro_depth = (S._macro_depth or 1) - 1
          S._macro_bindings[#S._macro_bindings] = nil
          if not _rok and not tostring(_rres):find("__RETURN__", 1, true) then error(_rres) end
        elseif f.transpiled and f.body then
          f.body(e.args, nil)
        else
          scopes[#scopes+1] = _scope_new(true)
          local _sc4 = scopes[#scopes]
          for _idx4, _pn4 in ipairs(f.params or {}) do _scope_set(_sc4, _pn4, e.args[_idx4]) end
          _sc4._argv = e.args; _sc4._argc_params = #(f.params or {})
          local _sf = S._fn_dir_scope
          S._fn_dir_scope_stack = S._fn_dir_scope_stack or {}; S._fn_dir_scope_stack[#S._fn_dir_scope_stack+1] = #scopes - 1
          S._fn_dir_scope = #scopes - 1
          local _rok2, _rres2
          if f.transpiled and f.body then _rok2, _rres2 = pcall(f.body, e.args, nil) else _rok2, _rres2 = pcall(do_execute_nodes, f.nodes, f.lo, f.hi) end
          if S._fn_dir_scope_stack and #S._fn_dir_scope_stack > 0 then S._fn_dir_scope_stack[#S._fn_dir_scope_stack] = nil end
          S._fn_dir_scope = _sf
          table.remove(scopes)
          if not _rok2 and not tostring(_rres2):find("__RETURN__", 1, true) then error(_rres2) end
        end
      elseif type(f) == "function" then
        f(e.args)
      end
    end)
    while #scopes > saved_nscopes do table.remove(scopes) end
    for _k in pairs(e.scope._own) do if _snap_own[_k] == nil then _scope_del(e.scope, _k) end end
    for _k, _v in pairs(_snap_own) do _scope_set(e.scope, _k, _v) end
    table.remove(dir_stack)
    if not _ok then error(_res) end
    if _ep2_on then S._defer_by = S._defer_by or {}; local _fnk = tostring(e.fn and (e.fn.name or type(e.fn))); local _rec = S._defer_by[_fnk]; if not _rec then _rec = {n = 0, t = 0}; S._defer_by[_fnk] = _rec end; _rec.n = _rec.n + 1; _rec.t = _rec.t + (_now() - _de_t0) end
  end
  if _ep2_on then S._drain_t = (S._drain_t or 0) + (_now() - _dr_t0); S._drain_n = (S._drain_n or 0) + 1 end
end
local function cur_dir() return dir_stack[#dir_stack] end
S._cur_dir_fn = cur_dir
-- project stack
local projects = {} -- {name, version, src, bin}
-- global registries for emission
local installs = {} -- list of tables
local customs = {}  -- list: {kind="output"/"target", outputs{}, depends{}, command{}, comment, workdir, byproducts{}}
local custom_targets = {} -- name -> true
local tests_list = {}
local subdirs = {}  -- binary dirs used
local configure_outputs = {} -- files written by configure_file (for dep tracking)
local dir_defs = {} -- per-directory add_definitions/add_compile_options/include_directories/link_directories accumulated?
local gen_headers = {} -- files generated at configure time (configure_file outputs)

local function var_or(name, default)
  local v = get_var(name); if v == nil then return default end; return v
end

-- ============ name helpers ============
local function basename(p) return (p:gsub(".*/", "")) end
local function dirname(p)
  local d = p:match("^(.*)/[^/]*$"); if not d or d == "" then return "." end; return d
end
local function ext_of(p) return p:match("(%.[^/]*)$") or "" end
-- Oracle EXT/NAME_WE split at the FIRST dot (x.tar.gz -> x);
-- stem_of below keeps last-dot semantics for AUTOMOC stems.
-- No new local here: the main chunk sits at the Lua limit.
local function stem_of(p)
  local b = basename(p)
  -- Strip only the final extension: properties-view.moc.hpp keeps
  -- its .moc part so AUTOMOC stems stay distinct from the plain
  -- header (oracle mocs both files separately).
  local d = b:match("^.*()%.")
  if d then return b:sub(1, d - 1) end
  return b
end

-- ============ ${} and $<...> expansion ============
local function expand_genex_in_string(s, ctx_target)
  -- ctx_target: target name or nil. Handles subset; unknown genex -> keep flag text dropped with warning once.
  if not s:find("$<", 1, true) then return s end
  local warned = {}
  local _gx_memo = {}
  local _eval_expr_impl = nil
  local function eval_expr(expr)
    local _mk = tostring(ctx_target or "")
    local _hit = _gx_memo[_mk .. "\0" .. tostring(expr)]
    if _hit ~= nil then return _hit end
    local _r = _eval_expr_impl(expr)
    _gx_memo[_mk .. "\0" .. tostring(expr)] = _r
    return _r
  end
  _eval_expr_impl = function(expr)
    -- expr without outer $< >
    -- $<BOOL:x>, $<CONFIG:x>, $<COMPILE_LANGUAGE:C>, $<C_COMPILER_ID>, $<CXX_COMPILER_ID>
    local inner = expr
    local function gtrim(x) return (tostring(x):gsub("^%s+", ""):gsub("%s+$", "")) end
    local function sub(a) return eval_expr(a) end
    local _colon = inner:find(":", 1, true)
    local _head = _colon and inner:sub(1, _colon - 1) or inner
    local _rest = _colon and inner:sub(_colon + 1) or nil
    local boolm = (_head == "BOOL") and _rest or nil
    if boolm then
      local v = expand_genex_in_string(gtrim(boolm), ctx_target)
      v = expand_vars(v)
      return truthy(gtrim(v)) and "1" or ""
    end
    if _head == "AND" or _head == "OR" or _head == "NOT" then
      -- $<AND:a,b> $<OR:a,b> $<NOT:a> with nested genex args: evaluate recursively on comma split at depth0
      local op, rest = _head, _rest
      if op then
        local args = split_top(rest or "", ",")
        local vals = {}
        for _, a in ipairs(args) do
          local _at = gtrim(a)
          local _av
          if _at == "" then
            _av = ""
          elseif _at:find("$<", 1, true) then
            _av = expand_genex_in_string(_at, ctx_target)
          else
            _av = eval_expr(_at)
          end
          vals[#vals+1] = truthy(gtrim(_av))
        end
        if op == "AND" then for _, v in ipairs(vals) do if not v then return "0" end end; return "1" end
        if op == "OR" then for _, v in ipairs(vals) do if v then return "1" end end; return "0" end
        if op == "NOT" then return vals[1] and "0" or "1" end
      end
    end
    local ifm = (_head == "IF") and _rest or nil
    if ifm then
      local parts = split_top(ifm, ",")
      if #parts >= 2 then
        local c = expand_genex_in_string(gtrim(parts[1]), ctx_target)
        -- Branch text can hold a nested $<IF:...> from a variable value.
        -- Expand with the outermost-first expander, not the innermost
        -- gsub helper, or the nested IF loses its false branch.
        if truthy(gtrim(c)) then return expand_genex_in_string(parts[2] or "", ctx_target) else return expand_genex_in_string(parts[3] or "", ctx_target) end
      end
    end
    if inner == "COMMA" then return "," end
    if inner == "SEMICOLON" then return ";" end
    local _plat = (_head == "PLATFORM_ID" or _head == "SYSTEM_NAME") and _rest or nil
    if _plat ~= nil then
      local _sn = get_var("CMAKE_SYSTEM_NAME") or ""
      return (_sn == _plat) and _plat or ""
    end
    if inner == "PLATFORM_ID" or inner == "SYSTEM_NAME" then return get_var("CMAKE_SYSTEM_NAME") or "" end
    local _hp = (_head == "HOST_SYSTEM_NAME") and _rest or nil
    if _hp ~= nil then
      local _hn = get_var("CMAKE_HOST_SYSTEM_NAME") or ""
      return (_hn == _hp) and _hp or ""
    end
    if inner == "HOST_SYSTEM_NAME" then return get_var("CMAKE_HOST_SYSTEM_NAME") or "" end
    local cfg = (_head == "CONFIG") and _rest or nil
    if cfg then
      local bt = get_var("CMAKE_BUILD_TYPE") or ""
      return (bt == cfg) and cfg or ""
    end
    if inner == "CONFIG" then local bt = get_var("CMAKE_BUILD_TYPE"); if truthy(bt) then return bt end; return "" end
    if _head == "COMPILE_LANGUAGE" then
      local lang = _rest
      local c = (S and S._genex_lang) or (ctx_target and targets[resolve_target(ctx_target)] and targets[resolve_target(ctx_target)].lang) or "C"
      if lang then
        for _l in tostring(lang):gmatch("[^,]+") do
          if c == _l then return c end
        end
      end
      return ""
    end
    if _head == "COMPILE_LANG_AND_ID" or _head == "COMPILE_ID" then
      local rest = _rest
      local lang, ids = rest:match("^([^,]+),(.*)$")
      if lang and ids then
        local c = (S and S._genex_lang) or (ctx_target and targets[resolve_target(ctx_target)] and targets[resolve_target(ctx_target)].lang) or "C"
        if c ~= lang then return "" end
        local id = get_var((lang == "CXX") and "CMAKE_CXX_COMPILER_ID" or "CMAKE_C_COMPILER_ID") or "Unknown"
        for one_id in ids:gmatch("[^,]+") do if id == one_id then return ("1") end end
        return ""
      end
      return ""
    end
    if _head == "COMPILER_ID" then
      local lang = _rest
      local id = get_var((lang == "CXX") and "CMAKE_CXX_COMPILER_ID" or "CMAKE_C_COMPILER_ID") or "Unknown"
      return id
    end
    if _head == "C_COMPILER_ID" or inner == "C_COMPILER_ID" then
      local id = get_var("CMAKE_C_COMPILER_ID") or "Unknown"
      local want = (_head == "C_COMPILER_ID") and _rest or nil
      if want then
        for _wid in tostring(want):gmatch("[^,]+") do if gtrim(_wid) == id then return id end end
        return ""
      end
      return id
    end
    if _head == "CXX_COMPILER_ID" or inner == "CXX_COMPILER_ID" then
      local id = get_var("CMAKE_CXX_COMPILER_ID") or "Unknown"
      local want = (_head == "CXX_COMPILER_ID") and _rest or nil
      if want then
        for _wid in tostring(want):gmatch("[^,]+") do if gtrim(_wid) == id then return id end end
        return ""
      end
      return id
    end
    if _head == "BUILD_INTERFACE" or _head == "BUILD_LOCAL_INTERFACE" then return expand_genex_in_string(expand_vars(_rest or ""), ctx_target) end
    if _head == "INSTALL_INTERFACE" then return "" end
    if _head == "LINK_ONLY" then return expand_genex_simple(_rest or "") end
    if _head == "GENEX_EVAL" then
      local _ge = _rest or ""
      local _gv = expand_genex_in_string(_ge, ctx_target)
      _gv = expand_vars(_gv)
      return expand_genex_in_string(_gv, ctx_target)
    end
    if _head == "FILTER" or _head == "REMOVE_DUPLICATES" or _head == "JOIN" then
      local _fhead = _head
      if _fhead == "FILTER" and inner:match("^FILTER:.+,[^,]+,[^,]+$") then
        local _frest2 = inner:sub(8)
        local _fmode2 = _frest2:match(",([^,]+),([^,]+)$")
        local _fre2 = _frest2:match(",[^,]+,([^,]+)$")
        local _flistexpr2 = _frest2:sub(1, #_frest2 - (#_fmode2 or 0) - (#_fre2 or 0) - 2)
        local _flist2 = expand_genex_in_string(_flistexpr2, ctx_target)
        local _fkeep2 = {}
        for _, _fe2 in ipairs(list_of(_flist2)) do
          local _ism2 = _fe2:find(_fre2) ~= nil
          if (_fmode2 == "INCLUDE" and _ism2) or (_fmode2 == "EXCLUDE" and not _ism2) then _fkeep2[#_fkeep2+1] = _fe2 end
        end
        return table.concat(_fkeep2, ";")
      end
      local _fparts = split_top(inner, ":")
      if _fparts[1] == "FILTER" and #_fparts >= 4 then
        local _frest = table.concat(_fparts, ":", 2)
        local _fcparts = split_top(_frest, ",")
        if #_fcparts < 3 then return "" end
        local _flist = expand_genex_in_string(_fcparts[1], ctx_target)
        local _fmode = _fcparts[2]
        local _fre = table.concat(_fcparts, ",", 3)
        local _fkeep = {}
        for _, _fe in ipairs(list_of(_flist)) do
          local _ism = _fe:find(_fre) ~= nil
          if (_fmode == "INCLUDE" and _ism) or (_fmode == "EXCLUDE" and not _ism) then _fkeep[#_fkeep+1] = _fe end
        end
        return table.concat(_fkeep, ";")
      end
      if _fparts[1] == "REMOVE_DUPLICATES" and #_fparts >= 2 then
        local _rlist = expand_genex_in_string(table.concat(_fparts, ":", 2), ctx_target)
        local _rseen = {}; local _rout = {}
        for _, _re in ipairs(list_of(_rlist)) do
          if not _rseen[_re] then _rseen[_re] = true; _rout[#_rout+1] = _re end
        end
        return table.concat(_rout, ";")
      end
      if _fparts[1] == "JOIN" and #_fparts >= 3 then
        local _jrest = table.concat(_fparts, ":", 2)
        local _jcparts = split_top(_jrest, ",")
        if #_jcparts < 2 then return "" end
        local _jlist = expand_genex_in_string(_jcparts[1], ctx_target)
        local _jglue = table.concat(_jcparts, ",", 2)
        if _jglue == "$<COMMA>" or _jglue == "COMMA" then _jglue = "," end
        _jglue = _jglue:gsub("%$<COMMA>", ",")
        local _jparts = {}
        for _, _je in ipairs(list_of(_jlist)) do _jparts[#_jparts+1] = _je end
        return table.concat(_jparts, _jglue)
      end
    end
    if _head == "TARGET_PROPERTY" then
      local tn2, prop2 = inner:match("^TARGET_PROPERTY:([^,]+),(.+)$")
      if prop2 == nil then
        prop2 = inner:match("^TARGET_PROPERTY:(.+)$")
        tn2 = ctx_target
      end
      if tn2 and tostring(tn2):find("$<", 1, true) then tn2 = expand_genex_in_string(tostring(tn2), ctx_target) end
      local tt2 = tn2 and targets[resolve_target(tn2)]
      if tt2 and prop2 then
        if prop2 == "INCLUDE_DIRECTORIES" then
          local parts, _seenp = {}, {}
          local function _addp(x)
            local sx = tostring(x)
            if sx ~= "" and sx:sub(1,1) ~= "/" and not sx:find("$<", 1, true) then
              sx = (tt2.dir_src or ".") .. "/" .. sx
            end
            if sx ~= "" and not _seenp[sx] then _seenp[sx] = true; parts[#parts+1] = sx end
          end
          for _, x in ipairs(tt2.includes_priv or {}) do _addp(x) end
          if S._collect_link_interface then
            local _ci_incs = S._collect_link_interface(tt2)
            for _, x in ipairs(_ci_incs or {}) do _addp(x) end
          end
          if tt2._autogen_dir then _addp(tostring(tt2._autogen_dir) .. "/include") end
          local _pv = table.concat(parts, ";")
          if _pv:find("$<", 1, true) then _pv = expand_genex_in_string(_pv, ctx_target) end
          return _pv
        end
        if prop2 == "COMPILE_DEFINITIONS" or prop2 == "COMPILE_OPTIONS" then
          local _isdefs = (prop2 == "COMPILE_DEFINITIONS")
          local _arr = _isdefs and tt2.defs_priv or tt2.opts_priv
          local _raw = {}
          for _, x in ipairs(_arr or {}) do _raw[#_raw+1] = x end
          local _pv = tt2.props[prop2] or ""
          if S._is_rope(_pv) then _pv = S._rope_flat(_pv) end
          if _pv ~= "" then
            for _, x in ipairs(split_top(tostring(_pv), ";")) do _raw[#_raw+1] = x end
          end
          if S._collect_link_interface then
            local _ci_incs, _ci_defs, _ci_opts = S._collect_link_interface(tt2)
            local _extra = _isdefs and _ci_defs or _ci_opts
            for _, x in ipairs(_extra or {}) do _raw[#_raw+1] = x end
          end
          local _exp = S._expand_tokens_for_target and S._expand_tokens_for_target(_raw, tt2.name) or _raw
          return table.concat(_exp, ";")
        end
        if prop2 == "INTERFACE_COMPILE_DEFINITIONS" or prop2 == "INTERFACE_COMPILE_OPTIONS" then
          local parts, _seenp = {}, {}
          local function _addv(x)
            local sx = tostring(x)
            if sx ~= "" and not _seenp[sx] then _seenp[sx] = true; parts[#parts+1] = sx end
          end
          local _arr = (prop2 == "INTERFACE_COMPILE_DEFINITIONS") and tt2.defs_pub or tt2.opts_pub
          for _, x in ipairs(_arr or {}) do _addv(x) end
          local _pv = tt2.props[prop2] or ""
          if S._is_rope(_pv) then _pv = S._rope_flat(_pv) end
          if _pv ~= "" then
            for _, x in ipairs(split_top(tostring(_pv), ";")) do _addv(x) end
          end
          local _out = table.concat(parts, ";")
          if _out:find("$<", 1, true) then _out = expand_genex_in_string(_out, ctx_target) end
          return _out
        end
        if prop2 == "SOURCES" then
          local parts = {}
          for _, x in ipairs(tt2.sources or {}) do
            local _sx = tostring(x)
            if _sx:sub(1,1) ~= "/" then _sx = tt2.dir_src .. "/" .. _sx end
            parts[#parts+1] = _sx
          end
          return table.concat(parts, ";")
        end
        if prop2 == "INTERFACE_INCLUDE_DIRECTORIES" then
          local parts = {}
          for _, x in ipairs(tt2.includes_pub or {}) do parts[#parts+1] = tostring(x) end
          -- also the target's own src/bin when INCLUDE_CURRENT_DIR_IN_INTERFACE
          if truthy(get_var("CMAKE_INCLUDE_CURRENT_DIR_IN_INTERFACE")) then
            parts[#parts+1] = tt2.dir_src; parts[#parts+1] = tt2.dir_bin
          end
          local _pv = table.concat(parts, ";")
          if _pv:find("$<", 1, true) then _pv = expand_genex_in_string(_pv, ctx_target) end
          return _pv
        end
        local _tpv = tt2.props[prop2] or ""; if S._is_rope(_tpv) then _tpv = S._rope_flat(_tpv) end
        if (_tpv == nil or _tpv == "") and S._std_target_prop then
          local _spv = S._std_target_prop(tt2, prop2)
          if _spv ~= nil then _tpv = tostring(_spv) end
        end
        if type(_tpv) == "string" and _tpv:find("$<", 1, true) then _tpv = expand_genex_in_string(_tpv, ctx_target) end
        return _tpv
      end
      return ""
    end
    if _head == "TARGET_OBJECTS" then
      local tn2 = inner:match("^TARGET_OBJECTS:(.+)$")
      local tt2 = tn2 and targets[resolve_target(tn2)]
      if tt2 then
        local objs = {}
        for _, s in ipairs(tt2.sources or {}) do
          if classify_source(s) == "C" or classify_source(s) == "CXX" or classify_source(s) == "ASM" then objs[#objs+1] = "$( " .. resolve_target(tn2) .. "_OBJS)" end
        end
        -- emitter handles objects via _OBJS vars; return var ref once per target (deduped by caller lists)
        if #objs > 0 then return "$(" .. resolve_target(tn2) .. "_OBJS)" end
      end
      return ""
    end
    if _head == "TARGET_FILE" then
      local tn = inner:match("^TARGET_FILE:(.*)$")
      if tn and tn:find("$<", 1, true) then tn = expand_genex_in_string(tn, ctx_target) end
      local t = tn and targets[resolve_target(tn)]
      if not t and tn then t = targets[tostring(tn):gsub("^.*::", "")] end
      if t then return target_output_path(t) end
      return ""
    end
    if _head == "TARGET_NAME" then
      local tn = inner:match("^TARGET_NAME:(.*)$")
      if tn and targets[resolve_target(tn)] then return resolve_target(tn) end
      return ""
    end
    if _head == "TARGET_NAME_IF_EXISTS" then
      local tn = inner:match("^TARGET_NAME_IF_EXISTS:(.*)$")
      -- Real name (with namespace as written) when the target exists, else
      -- empty. Returned text goes through link emission like a target name.
      if tn and targets[resolve_target(tn)] then return tostring(tn) end
      return ""
    end
    if _head == "TARGET_EXISTS" then
      local tn = inner:match("^TARGET_EXISTS:(.*)$")
      if tn and targets[resolve_target(tn)] then return "1" end
      return ""
    end
    if _head == "TARGET_FILE_DIR" then
      local tn = inner:match("^TARGET_FILE_DIR:(.*)$")
      if tn and tn:find("$<", 1, true) then tn = expand_genex_in_string(tn, ctx_target) end
      local t = tn and targets[resolve_target(tn)]
      if not t and tn then t = targets[tostring(tn):gsub("^.*::", "")] end
      if t then return dirname(target_output_path(t)) end
      return ""
    end
    if _head == "TARGET_FILE_NAME" or _head == "TARGET_LINKER_FILE"
        or _head == "TARGET_LINKER_FILE_NAME" or _head == "TARGET_LINKER_FILE_DIR"
        or _head == "TARGET_SONAME_FILE" or _head == "TARGET_SONAME_FILE_NAME"
        or _head == "TARGET_SONAME_FILE_DIR"
        or _head == "TARGET_FILE_PREFIX" or _head == "TARGET_FILE_SUFFIX"
        or _head == "TARGET_FILE_BASE_NAME" then
      local tn = inner:match("^[^:]+:(.*)$")
      if tn and tn:find("$<", 1, true) then tn = expand_genex_in_string(tn, ctx_target) end
      local t = tn and targets[resolve_target(tn)]
      if not t and tn then t = targets[tostring(tn):gsub("^.*::", "")] end
      if not t then return "" end
      local pfx = t.props.PREFIX
      if pfx == nil then
        if t.type == "STATIC" or t.type == "SHARED" or t.type == "MODULE" then pfx = "lib" else pfx = "" end
      end
      local sfx = t.props.SUFFIX
      if sfx == nil then
        if t.type == "STATIC" then sfx = ".a"
        elseif t.type == "SHARED" or t.type == "MODULE" then sfx = ".so"
        elseif t.type == "OBJECT" then sfx = ".o"
        else sfx = "" end
      end
      pfx = tostring(pfx); sfx = tostring(sfx)
      if _head == "TARGET_FILE_PREFIX" then return pfx end
      if _head == "TARGET_FILE_SUFFIX" then return sfx end
      local outname = t.props.OUTPUT_NAME
      if outname == nil or outname == false or outname == "" then outname = t.name end
      if tostring(outname):find("$<", 1, true) then outname = expand_genex_in_string(tostring(outname), t.name) end
      outname = tostring(outname)
      if _head == "TARGET_FILE_BASE_NAME" then return outname end
      local full = target_output_path(t)
      local lname = pfx .. outname .. sfx
      local soname = lname
      if t.type == "SHARED" then
        local ver = t.props.SONAME or t.props.SOVERSION or t.props.VERSION
        if ver ~= nil and tostring(ver) ~= "" then soname = lname .. "." .. tostring(ver) end
      end
      if _head == "TARGET_FILE_NAME" then return full:match("[^/]+$") or "" end
      if _head == "TARGET_LINKER_FILE_NAME" then return lname end
      if _head == "TARGET_LINKER_FILE"
          or _head == "TARGET_LINKER_FILE_DIR" then
        local d = dirname(full)
        if _head == "TARGET_LINKER_FILE_DIR" then return d end
        return (d == "." and lname or (d .. "/" .. lname))
      end
      if _head == "TARGET_SONAME_FILE_NAME" then return soname end
      if _head == "TARGET_SONAME_FILE" or _head == "TARGET_SONAME_FILE_DIR" then
        local d = dirname(full)
        if _head == "TARGET_SONAME_FILE_DIR" then return d end
        return (d == "." and soname or (d .. "/" .. soname))
      end
      return ""
    end
    if _head == "STREQUAL" then
      local _srest = _rest or ""
      local _sparts = split_top(_srest, ",")
      if #_sparts >= 2 then
        local a = _sparts[1]
        local b = table.concat(_sparts, ",", 2)
        local _av = gtrim(expand_genex_in_string(a, ctx_target))
        local _bv = gtrim(expand_genex_in_string(b, ctx_target))
        _av = gtrim(expand_vars(_av)); _bv = gtrim(expand_vars(_bv))
        return (_av == _bv) and "1" or "0"
      end
    end
    if _head == "EQUAL" then
      local _erest = _rest or ""
      local _eparts = split_top(_erest, ",")
      if #_eparts >= 2 then
        local _av2 = expand_vars(expand_genex_in_string(_eparts[1], ctx_target))
        local _bv2 = expand_vars(expand_genex_in_string(table.concat(_eparts, ",", 2), ctx_target))
        return (tonumber(_av2) == tonumber(_bv2)) and "1" or "0"
      end
    end
    -- $<cond:result> generic: cond is a genex or a literal value.
    -- Split at the first colon at genex depth 0 so a nested $<CONFIG:x>
    -- in cond position stays whole.
    local _gparts = split_top(inner, ":")
    if #_gparts >= 2 then
      local cond = _gparts[1]
      local res = table.concat(_gparts, ":", 2)
      local _cv = gtrim(cond)
      if _cv:match("^%$<") and _cv:sub(-1) == ">" then
        _cv = expand_genex_in_string(_cv, ctx_target)
      end
      local cv = eval_expr(gtrim(_cv))
      if truthy(gtrim(cv)) then return expand_genex_in_string(res, ctx_target) end
      return ""
    end
    -- bare literal / identifier: evaluates to itself (e.g. cond "1", "GNU")
    if inner:sub(1, 1) == ":" then return "" end
    if not warned[inner] and inner:find("$<", 1, true) then
      warned[inner] = true
      io.stderr:write("cfake: warning: unsupported generator expression $<" .. inner .. "> dropped\n")
      return ""
    end
    return inner
  end
  function expand_genex_simple(s2)
    return (s2:gsub("%$<([^<>]*)>", function(e) local _r = eval_expr(e); if S._is_rope(_r) then _r = S._rope_flat(_r) end; return _r end))
  end
  -- Expand via one C scan when available. The scanner emits a
  -- flat pre-order token list (text/open/sep/text/close) with
  -- depths. This driver rebuilds each top-level expr text from
  -- its token span, evaluates it with eval_expr, and splices the
  -- value into a part list. The result joins once. The old driver
  -- rescanned and recopied the whole string per genex.
  -- Falls back to the old loop without repl.genex_scan.
  local s2 = nil
  if repl.genex_scan then
    local _gs_t0 = _ep2_on and _now() or 0
    local _toks = repl.genex_scan(s)
    local _nt = _toks.n or 0
    local _dep = _toks.d
    if (_toks.open or 0) == 0 and _nt > 0 then
      local _parts = {}
      local _i = 1
      local _guard2 = 0
      while _i <= _nt do
        _guard2 = _guard2 + 1
        if _guard2 > 100000 then break end
        local _kind = _toks[2 * _i - 1]
        local _txt = _toks[2 * _i]
        if _kind == "t" then
          _parts[#_parts+1] = _txt
          _i = _i + 1
        elseif _kind == "o" and (_dep[_i] or 0) == 1 then
          -- find the matching close for this open
          local _j = _i + 1
          local _lvl = 1
          while _j <= _nt and _lvl > 0 do
            local _k2 = _toks[2 * _j - 1]
            if _k2 == "o" then _lvl = _lvl + 1
            elseif _k2 == "c" then _lvl = _lvl - 1 end
            if _lvl > 0 then _j = _j + 1 end
          end
          if _lvl == 0 and _j <= _nt then
            -- rebuild the inner expr text from tokens _i+1 .. _j-1
            -- plus the header as the first segment
            local _inner_parts = {}
            local _hdr = _txt
            local _lastsep = nil
            local _seg = {}
            local _seg1 = true
            if _hdr ~= "" then _seg[#_seg+1] = _hdr end
            for _m = _i + 1, _j - 1 do
              local _mk = _toks[2 * _m - 1]
              if _mk == "o" then
                if _seg1 and _hdr ~= "" then _seg[#_seg+1] = "$<"
                elseif _seg1 then _seg[#_seg+1] = "$<"
                else _seg[#_seg+1] = "$<" end
                _seg1 = false
                if _toks[2 * _m] ~= "" then _seg[#_seg+1] = _toks[2 * _m] end
              elseif _mk == "c" then
                _seg[#_seg+1] = ">"
              elseif _mk == "s" then
                _seg[#_seg+1] = _toks[2 * _m]
              else
                _seg[#_seg+1] = _toks[2 * _m]
              end
            end
            local _expr = table.concat(_seg)
            -- header separator rebuild: when the first body token is
            -- a separator, the header needs its separator char before
            -- the body. The scanner stores header without the sep.
            local _first = _toks[2 * (_i + 1) - 1]
            if _first == "s" then
              local _sepch = _toks[2 * (_i + 1)]
              _expr = _hdr .. _sepch .. table.concat(_seg):sub(#_hdr + 1)
              -- seg starts with header already; rebuild cleanly:
              local _sp = {_hdr, _sepch}
              for _m = _i + 2, _j - 1 do
                local _mk2 = _toks[2 * _m - 1]
                if _mk2 == "o" then _sp[#_sp+1] = "$<"; if _toks[2 * _m] ~= "" then _sp[#_sp+1] = _toks[2 * _m] end
                elseif _mk2 == "c" then _sp[#_sp+1] = ">"
                else _sp[#_sp+1] = _toks[2 * _m] end
              end
              _expr = table.concat(_sp)
            end
            local _val = eval_expr(_expr)
            if _val == "$<" .. _expr .. ">" then _val = "" end
            if S._is_rope(_val) then _val = S._rope_flat(_val) end; _parts[#_parts+1] = _val
            _i = _j + 1
          else
            -- unmatched open: keep the rest as literal text
            _parts[#_parts+1] = "$<" .. _hdr
            _i = _i + 1
          end
        else
          _parts[#_parts+1] = _txt or ""
          _i = _i + 1
        end
      end
      s2 = table.concat(_parts)
      if _ep2_on then _ep2.gscan = (_ep2.gscan or 0) + (_now() - _gs_t0) end
    end
  end
  if s2 == nil then
  -- Expand outermost first by matching $< with its paired >. A paired
  -- outer pass lets AND/OR/CONFIG see nested operands whole. Innermost
  -- first breaks when a result still holds a nested > such as -Werror>.
  s2 = s
  local _guard = 0
  while true do
    _guard = _guard + 1
    if _guard > 200 then break end
    local a2 = s2:find("$<", 1, true)
    if not a2 then break end
    local _depth = 0
    local _b2 = nil
    local _j = a2
    while _j <= #s2 do
      if s2:sub(_j, _j + 1) == "$<" then _depth = _depth + 1; _j = _j + 2
      elseif s2:sub(_j, _j) == ">" then
        _depth = _depth - 1
        if _depth == 0 then _b2 = _j; break end
        _j = _j + 1
      else _j = _j + 1 end
    end
    if not _b2 then break end
    local expr = s2:sub(a2 + 2, _b2 - 1)
    local val = eval_expr(expr)
    if val == s2:sub(a2, _b2) then val = "" end
    s2 = s2:sub(1, a2 - 1) .. val .. s2:sub(_b2 + 1)
  end
  end
  return s2
end
function split_top(s, sep)
  if repl.split_top then return repl.split_top(s, sep) end
  local _st_t0 = _ep2_on and _now() or 0
  local out = {}; local depth = 0; local cur = ""
  local i = 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == "$" and s:sub(i + 1, i + 1) == "<" then depth = depth + 1; cur = cur .. "$<"; i = i + 2
    elseif c == ">" and depth > 0 then depth = depth - 1; cur = cur .. c; i = i + 1
    elseif c == sep and depth == 0 then out[#out+1] = cur; cur = ""; i = i + 1
    else cur = cur .. c; i = i + 1 end
  end
  out[#out+1] = cur
  if _ep2_on then S._spt_t = (S._spt_t or 0) + (_now() - _st_t0); S._spt_n = (S._spt_n or 0) + 1; S._spt_c = (S._spt_c or 0) + #s end
  return out
end
function _get_env(name)
  if S._env_overrides and S._env_overrides[name] ~= nil then
    local v = S._env_overrides[name]
    if v == false then return nil end
    return v
  end
  return os.getenv(name)
end

function expand_vars(s)
  if type(s) ~= "string" then return s end
  if s:find("$CACHE{", 1, true) then
    local _changed = true
    while _changed do
      _changed = false
      s = s:gsub("%$CACHE{([^${}]+)}", function(nm)
        _changed = true
        local v = cache_vars[nm]
        if v == nil then v = get_var(nm) end
        if S._is_rope and S._is_rope(v) then v = S._rope_flat(v) end
        return v == nil and "" or tostring(v)
      end)
    end
  end
  if repl.expand_vars then
    local _lk = function(nm)
      if S._macro_bindings and #S._macro_bindings > 0 then
        local _topf = S._macro_bindings[#S._macro_bindings]
        local _tv = _topf[nm]
        if _tv ~= nil then return tostring(_tv) end
        for _fi = #S._macro_bindings - 1, 1, -1 do
          local _fv = S._macro_bindings[_fi][nm]
          if _fv ~= nil then return tostring(_fv) end
        end
      end
      local v = get_var(nm)
      return v == nil and "" or tostring(v)
    end
    local _en = function(nm) return _get_env(nm) or "" end
    return repl.expand_vars(s, _lk, _en)
  end
  if not s:find("${", 1, true) and not s:find("$ENV{", 1, true) and not s:find("\002", 1, true) then return s end
  -- Pattern pass. gsub finds each reference in one scan. Plain text
  -- between references copies in bulk. Nested names recurse through
  -- the name part only. Values never rescan.
  local function lookup(nm)
    if S._macro_bindings and #S._macro_bindings > 0 then
      local _topf = S._macro_bindings[#S._macro_bindings]
      local _tv = _topf[nm]
      if _tv ~= nil then return _tv end
      for _fi = #S._macro_bindings - 1, 1, -1 do
        local _fv = S._macro_bindings[_fi][nm]
        if _fv ~= nil then return _fv end
      end
    end
    local v = get_var(nm)
    return v == nil and "" or tostring(v)
  end
  local function resolve_ref(inner, is_env)
    if is_env then return _get_env(inner) or "" end
    local nm = inner
    if nm:find("${", 1, true) or nm:find("$ENV{", 1, true) then nm = expand_vars(nm) end
    return lookup(nm)
  end
  local out = {}
  local pos = 1
  local n = #s
  while pos <= n do
    local a, b = s:find("${", pos, true)
    local ea, eb = s:find("$ENV{", pos, true)
    local p2, is_env
    if a and eb and ea < a then p2, is_env = ea, true
    elseif a then p2 = a
    elseif ea then p2, is_env = ea, true
    end
    if not p2 then
      out[#out+1] = s:sub(pos)
      break
    end
    if p2 > pos then out[#out+1] = s:sub(pos, p2 - 1) end
    local name_start = p2 + (is_env and 5 or 2)
    local depth = 1
    local j = name_start
    while j <= n and depth > 0 do
      local two = s:sub(j, j + 1)
      if two == "${" then depth = depth + 1; j = j + 2
      elseif s:sub(j, j) == "}" then depth = depth - 1; j = j + 1
      else j = j + 1 end
    end
    if depth == 0 then
      out[#out+1] = resolve_ref(s:sub(name_start, j - 2), is_env)
      pos = j
    else
      out[#out+1] = s:sub(p2)
      break
    end
  end
  local joined = table.concat(out)
  if joined:find("\002", 1, true) then joined = joined:gsub("\002", "$") end
  return joined
end
local ere_find
local ere_replace_all
-- Shared helpers for transpiled inline forms. Each mirrors the
-- registered handler semantics exactly. The emitter falls back
-- to dispatch for every shape a helper does not claim.
local _inl_rt = (function()
local function _th_raw_of(name)
  local _rv, _ri, _rp = _resolve_name(name)
  if _rp and _rv ~= _UNDEF and _rv ~= nil then
    if _is_future(_rv) then _rv = _materialize_future(_rv) end
    if type(_rv) == "userdata" then return _rv, _ri end
    return nil, _ri
  end
  local _cv = cache_vars[name]
  if _is_future(_cv) then _cv = _materialize_future(_cv) end
  if type(_cv) == "userdata" then return _cv, nil end
  return nil, nil
end
local function _val_of(name)
  if S._macro_bindings and #S._macro_bindings > 0 then
    local _topf = S._macro_bindings[#S._macro_bindings]
    local _tv = _topf[name]
    if _tv ~= nil then return tostring(_tv) end
    for _fi = #S._macro_bindings - 1, 1, -1 do
      local _fv = S._macro_bindings[_fi][name]
      if _fv ~= nil then return tostring(_fv) end
    end
  end
  local v = get_var(name)
  return v == nil and "" or tostring(v)
end
local function _count_list(s)
  if s == "" then return 0 end
  local _, n = s:gsub(";", "")
  if n == 0 then return 1 end
  local _, esc = s:gsub("\\;", "")
  return n - esc + 1
end
local function _get_list_elem(s, idx)
  if repl.list_get then
    local _r = repl.list_get(tostring(s == nil and "" or s), idx)
    if _r ~= nil then return _r end
  end
  if idx < 0 then idx = _count_list(s) + idx end
  local pos = 1
  local cur = 1
  local parts = {}
  local buf = {}
  local i = 1
  local n = #s
  while i <= n do
    local c = s:sub(i, i)
    if c == "\\" and s:sub(i + 1, i + 1) == ";" then buf[#buf+1] = ";"; i = i + 2
    elseif c == "\001" then buf[#buf+1] = ";"; i = i + 1
    elseif c == ";" then parts[#parts+1] = table.concat(buf); buf = {}; i = i + 1
    else buf[#buf+1] = c; i = i + 1 end
  end
  if s ~= "" then parts[#parts+1] = table.concat(buf) end
  local v = parts[idx + 1]
  return v ~= nil and v or ""
end
local _TS_SENT = "\001EMPTY\001"
local function _ts_inline_set_eval(name, tbl)
  local vals = {}
  local has_qe = false
  local has_sent = false
  local rest_n = 0
  for _, it in ipairs(tbl) do
    if type(it) == "table" and rawget(it, "__quoted") then
      local v = it[1]
      if S._is_rope(v) then v = S._rope_flat(v) end
      if v == "" then has_qe = true end
      vals[#vals+1] = v
      rest_n = rest_n + 1
    elseif type(it) == "table" then
      for _, v in ipairs(it) do
        if v == _TS_SENT then has_sent = true
        else vals[#vals+1] = v end
        rest_n = rest_n + 1
      end
    else
      if it == _TS_SENT then has_sent = true
      else vals[#vals+1] = it end
      rest_n = rest_n + 1
    end
  end
  -- Unquoted-empty-only set unsets (sentinel without quoted empty).
  if rest_n > 0 and #vals == 0 and has_sent and not has_qe then
    local nm0 = tostring(name == nil and "" or name)
    if nm0 ~= "" then _scope_del(cur_scope(), nm0) end
    return
  end
  if rest_n > 0 and #vals == 0 and (has_qe or has_sent) then vals = {""} end
  local nm = tostring(name == nil and "" or name)
  if nm == "" then return end
  if #vals == 0 then
    _scope_set(cur_scope(), nm, _UNDEF)
    return
  end
  set_var(nm, table.concat(vals, ";"))
end
local function _join_elems(parts)
  return join_list(parts)
end
local function _ts_inline_list_append(varname, tbl)
  local name = tostring(varname == nil and "" or varname)
  if name == "" then return end
  local _raw4, _ri4, _rp4 = _resolve_name(name)
  local _base4 = nil
  if _rp4 and _raw4 ~= _UNDEF and _raw4 ~= nil then _base4 = _raw4
  else _base4 = cache_vars[name] end
  if type(_base4) == "userdata" and repl.th_append_elems then
    local _own4 = false
    if _rp4 and _ri4 and _ri4 == #scopes and scopes[_ri4] and _scope_has_own(scopes[_ri4], name) then
      local _h4 = rawget(scopes[_ri4], "__cfake_hist")
      local _e4 = _h4 and rawget(_h4, name)
      _own4 = true
      if _e4 ~= nil and #_e4.s > 1 then _own4 = false; for _i4 = 1, #_e4.s do if _e4.v[_i4] ~= _base4 then _own4 = false; break end end; if _own4 then _own4 = true end end
      -- single-entry hist or all-same-ud hist: own (loop above rechecks; all same means safe)
      if _e4 ~= nil and #_e4.s > 1 then local _allsame = true; for _i5 = 1, #_e4.s do if _e4.v[_i5] ~= _base4 then _allsame = false; break end end; _own4 = _allsame end
    end
    local _w4 = S._th_owned_clone(_base4, _own4)
    local _els = {}
    for _, it in ipairs(tbl) do
      if type(it) == "table" and rawget(it, "__quoted") then
        if it[1] == "" then _els[#_els+1] = ""
        else for _, part in ipairs(list_of(tostring(it[1]))) do _els[#_els+1] = part end end
      elseif type(it) == "table" then for _, v in ipairs(it) do if v ~= _TS_SENT then for _, part in ipairs(list_of(tostring(v))) do _els[#_els+1] = part end end end
      else if it ~= _TS_SENT then for _, part in ipairs(list_of(tostring(it))) do _els[#_els+1] = part end end end
    end
    if #_els > 0 then repl.th_append_elems(_w4, _els); set_var(name, _w4) end
    return
  end
  local cur_s = nil
  local _simple = true
  if S._is_rope(_base4) then
    if rawget(_base4, "_simple") ~= true then _simple = false end
  elseif _is_future(_base4) then
    cur_s = _materialize_future(_base4); _base4 = cur_s
    if cur_s ~= nil and (cur_s:find("\\;", 1, true) or cur_s:find("\001", 1, true)) then _simple = false end
  else
    cur_s = get_var(name)
    if cur_s ~= nil and (cur_s:find("\\;", 1, true) or cur_s:find("\001", 1, true)) then _simple = false end
  end
  if _simple then
    local _add = {}
    local _has = false
    for _, it in ipairs(tbl) do
      if type(it) == "table" and rawget(it, "__quoted") then
        local _v = tostring(it[1])
        if _v:find("\\;", 1, true) or _v:find("\001", 1, true) then _simple = false; break end
        _add[#_add+1] = _v; _has = true
      elseif type(it) == "table" then
        for _, v in ipairs(it) do
          if v ~= _TS_SENT then
            local _sv = tostring(v)
            if _sv:find("\\;", 1, true) or _sv:find("\001", 1, true) then _simple = false; break end
            _add[#_add+1] = _sv; _has = true
          end
        end
        if not _simple then break end
      else
        if it ~= _TS_SENT then
          local _sv = tostring(it)
          if _sv:find("\\;", 1, true) or _sv:find("\001", 1, true) then _simple = false; break end
          _add[#_add+1] = _sv; _has = true
        end
      end
    end
    if _simple and _has then
      local _joined = table.concat(_add, ";")
      if S._is_rope(_base4) then
        local _node = S._rope_append_node(_base4, {";", _joined})
        rawset(_node, "_simple", true)
        if (rawget(_node, "_elem_count") or 0) >= 64 and repl.th_new then
          local _ud4 = S._th_maybe(S._rope_flat(_node)); if type(_ud4) ~= "userdata" then _ud4 = nil end
          if _ud4 ~= nil then S._th_fresh[_ud4] = true; set_var(name, _ud4); return end
        end
        set_var(name, _node)
      elseif cur_s == nil or cur_s == "" then set_var(name, _joined)
      else
        if type(_base4) == "string" then
          local _node = S._rope_append_node(_base4, {";", _joined})
          rawset(_node, "_simple", true)
          if (rawget(_node, "_elem_count") or 0) >= 64 and repl.th_new then
            local _ud5 = S._th_maybe(S._rope_flat(_node)); if type(_ud5) ~= "userdata" then _ud5 = nil end
            if _ud5 ~= nil then S._th_fresh[_ud5] = true; set_var(name, _ud5); return end
          end
          set_var(name, _node)
        else
          set_var(name, (cur_s or "") .. ";" .. _joined)
        end
      end
      return
    end
    if _simple then return end
  end
  if cur_s == nil then cur_s = get_var(name) end
  local cur = {}
  if cur_s ~= nil and cur_s ~= "" then cur = list_of(cur_s) end
  for _, it in ipairs(tbl) do
    if type(it) == "table" and rawget(it, "__quoted") then
      if it[1] == "" then cur[#cur+1] = ""
      else for _, part in ipairs(list_of(tostring(it[1]))) do cur[#cur+1] = part end end
    elseif type(it) == "table" then
      for _, v in ipairs(it) do
        if v ~= _TS_SENT then
          for _, part in ipairs(list_of(tostring(v))) do cur[#cur+1] = part end
        end
      end
    else
      if it ~= _TS_SENT then
        for _, part in ipairs(list_of(tostring(it))) do cur[#cur+1] = part end
      end
    end
  end
  set_var(name, _join_elems(cur))
end
local function _deref_inline(x)
  local xs = tostring(x == nil and "" or x)
  if xs == "" or xs:find("[/\\; ]", 1, false) or xs:find(";", 1, true) or xs:sub(1, 1) == "/" or xs:sub(1, 1) == "-" then return xs end
  if xs:find("^%d+$") then return xs end
  local up = xs:upper()
  if up == "TRUE" or up == "FALSE" or up == "ON" or up == "OFF" or up == "YES" or up == "NO" or up == "NOTFOUND" then
    if S._macro_bindings and #S._macro_bindings > 0 then
      local _tf = S._macro_bindings[#S._macro_bindings]
      if _tf[xs] ~= nil then return tostring(_tf[xs]) end
    end
    local cv = get_var(xs)
    if cv == nil then return xs end
    return tostring(cv)
  end
  local vv = _val_of(xs)
  if vv ~= "" then return vv end
  if is_defined(xs) then return vv end
  return xs
end
local function _truthy_inline(tok, quoted)
  local ts = tostring(tok)
  local up = ts:upper()
  if up == "TRUE" or up == "ON" or up == "YES" or up == "1" then return true end
  if up == "FALSE" or up == "OFF" or up == "NO" or up == "0" or up == "N" or up == "IGNORE" or up == "NOTFOUND" then return false end
  if ts == "" then return false end
  if ts:find("/", 1, true) or ts:find(";", 1, true) or ts:find(" ", 1, true) then return truthy(ts) end
  if tonumber(ts) ~= nil then return truthy(ts) end
  if quoted then return truthy(ts) end
  local v = get_var(ts)
  if v ~= nil then return truthy(tostring(v)) end
  return false
end
local function _cond_op_ok(name)
  local v = _val_of(name)
  if v == "" then return false end
  if v:find(";", 1, true) or v:find("%s") then return false end
  return true
end
local function _cond_matches_inline(ltok, lq, rtok, has_cap_ref)
  local lt = lq and tostring(ltok) or _deref_inline(ltok)
  local rt = tostring(rtok)
  if has_cap_ref then local _r = ere_find(lt, rt, true); S._match_dirty = true; return _r end
  if S._match_dirty then
    set_var("CMAKE_MATCH_0", "")
    for _ci = 1, 9 do set_var("CMAKE_MATCH_" .. _ci, "") end
    S._match_dirty = false
  end
  if repl.ere_find then
    local _m = repl.ere_find(lt, rt, 1)
    return _m and true or false
  end
  local _lp = ere_to_lua(rt)
  local _ok2, _a2 = pcall(function() return lt:find(_lp) end)
  return (_ok2 and _a2 ~= nil) or false
end
local function _cond_bin_inline(uop, ltok, lq, rtok, rq)
  local lt = lq and tostring(ltok) or _deref_inline(ltok)
  local rt = rq and tostring(rtok) or _deref_inline(rtok)
  if uop == "STREQUAL" then return lt == rt end
  if uop == "STRLESS" then return lt < rt end
  if uop == "STRGREATER" then return lt > rt end
  if uop == "STRLESS_EQUAL" then return lt <= rt end
  if uop == "STRGREATER_EQUAL" then return lt >= rt end
  if uop == "EQUAL" then local _a, _b = tonumber(lt), tonumber(rt); return _a ~= nil and _b ~= nil and _a == _b end
  if uop == "LESS" then local _a, _b = tonumber(lt), tonumber(rt); if _a == nil or _b == nil then return false end; return _a < _b end
  if uop == "GREATER" then local _a, _b = tonumber(lt), tonumber(rt); if _a == nil or _b == nil then return false end; return _a > _b end
  if uop == "LESS_EQUAL" then
    if tostring(lt):find(".", 1, true) or tostring(rt):find(".", 1, true) then return version_cmp(lt, rt) <= 0 end
    return (tonumber(lt) or 0) <= (tonumber(rt) or 0)
  end
  if uop == "GREATER_EQUAL" then
    if tostring(lt):find(".", 1, true) or tostring(rt):find(".", 1, true) then return version_cmp(lt, rt) >= 0 end
    return (tonumber(lt) or 0) >= (tonumber(rt) or 0)
  end
  return false
end
local function _ts_inline_gfc(outvar, pathv, mode)
  local path = tostring(pathv == nil and "" or pathv)
  local r = nil
  if mode == "NAME" then r = basename(path)
  elseif mode == "DIRECTORY" or mode == "PATH" then r = dirname(path)
  elseif mode == "EXT" then local _fd = basename(path):find(".", 1, true); r = _fd and basename(path):sub(_fd) or ""
  elseif mode == "NAME_WE" then local _fd = basename(path):find(".", 1, true); r = _fd and basename(path):sub(1, _fd - 1) or basename(path)
  elseif mode == "REALPATH" then
    local abs = path
    if abs:sub(1, 1) ~= "/" then abs = (cur_dir().src or "") .. "/" .. abs end
    r = S._realpath_cached(abs)
    if r == nil then
      if r == nil then
        local parts = {}
        for comp in abs:gmatch("[^/]+") do
          if comp == ".." then table.remove(parts)
          elseif comp ~= "." and comp ~= "" then parts[#parts+1] = comp end
        end
        r = "/" .. table.concat(parts, "/")
      end
      S._realpath_cache[abs] = r
    end
  end
  if r == nil then return false end
  set_var(outvar, r)
  return true
end
local function _ts_inline_list_len(varname)
  local _ud = _th_raw_of(tostring(varname))
  if _ud ~= nil and repl.th_len then return repl.th_len(_ud) end
  local s = _val_of(tostring(varname))
  if s == "" then return 0 end
  if repl.list_len then return repl.list_len(s) end
  return _count_list(s)
end
local function _ts_inline_list_get(varname, idx)
  local s = _val_of(tostring(varname))
  return _get_list_elem(s, idx)
end
local function _ts_dispatch_list_get(varname, idx, outvar, file, line)
  do local _ud = _th_raw_of(tostring(varname))
    if _ud ~= nil and repl.th_get then
      local _n = repl.th_len(_ud)
      local _ii = idx; if _ii < 0 then _ii = _n + _ii end
      if _ii < 0 or _ii >= _n then
        local _loc = basename(tostring(file)) .. ":" .. tostring(line)
        if _n == 0 then io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(varname) .. ", " .. tostring(idx) .. " out of range (0, 0)\n\n")
        else io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(idx) .. " out of range (" .. tostring(-_n) .. ", " .. tostring(_n - 1) .. ")\n\n") end
        S.send_error = true; set_var(outvar, ""); return
      end
      set_var(outvar, repl.th_get(_ud, _ii)); return
    end
  end
  local s = _val_of(tostring(varname))
  local orig = idx
  if idx >= 0 and repl.list_get then
    local _r = repl.list_get(s, idx)
    if _r ~= nil then set_var(outvar, _r); return end
  end
  local n = _count_list(s)
  local ii = idx
  if ii < 0 then ii = n + ii end
  if ii < 0 or ii >= n then
    local _loc = basename(tostring(file)) .. ":" .. tostring(line)
    if n == 0 then
      io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(varname) .. ", " .. tostring(orig) .. " out of range (0, 0)\n\n")
    else
      io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(orig) .. " out of range (" .. tostring(-n) .. ", " .. tostring(n - 1) .. ")\n\n")
    end
    S.send_error = true
    set_var(outvar, "")
    return
  end
  set_var(outvar, _get_list_elem(s, orig))
end

local function _ts_dispatch_list_get2(outvar, liststr, idxstr, file, line, is_name)
  local idx = tonumber(tostring(idxstr))
  if idx == nil then
    local _loc = basename(tostring(file)) .. ":" .. tostring(line)
    io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(idxstr) .. " is not a valid index\n\n")
    S.send_error = true
    set_var(outvar, "")
    return
  end
  if is_name then
    local _ud = _th_raw_of(tostring(liststr))
    if _ud ~= nil and repl.th_get then
      local _n = repl.th_len(_ud)
      local _ii = idx; if _ii < 0 then _ii = _n + _ii end
      if _ii < 0 or _ii >= _n then
        local _loc = basename(tostring(file)) .. ":" .. tostring(line)
        if _n == 0 then io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(liststr) .. ", " .. tostring(idx) .. " out of range (0, 0)\n\n")
        else io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(idx) .. " out of range (" .. tostring(-_n) .. ", " .. tostring(_n - 1) .. ")\n\n") end
        S.send_error = true; set_var(outvar, ""); return
      end
      set_var(outvar, repl.th_get(_ud, _ii)); return
    end
  end
  local s = is_name and _val_of(tostring(liststr)) or tostring(liststr == nil and "" or liststr)
  local orig = idx
  if idx >= 0 and repl.list_get then
    local _r = repl.list_get(s, idx)
    if _r ~= nil then set_var(outvar, _r); return end
  end
  local n = _count_list(s)
  local ii = idx
  if ii < 0 then ii = n + ii end
  if ii < 0 or ii >= n then
    local _loc = basename(tostring(file)) .. ":" .. tostring(line)
    if n == 0 then
      io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(orig) .. " out of range (0, 0)\n\n")
    else
      io.stderr:write("CMake Error at " .. _loc .. " (list):\n  list index: " .. tostring(orig) .. " out of range (" .. tostring(-n) .. ", " .. tostring(n - 1) .. ")\n\n")
    end
    S.send_error = true
    set_var(outvar, "")
    return
  end
  if repl.list_get then
    local _r = repl.list_get(s, orig)
    if _r ~= nil then set_var(outvar, _r); return end
  end
  set_var(outvar, _get_list_elem(s, orig))
end
local function _ts_inline_regex_replace(outvar, pat, repl, ...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
  local _in = table.concat(parts, "")
  local _res = ere_replace_all(_in, tostring(pat), tostring(repl))
  set_var(outvar, _res ~= nil and _res or _in)
end
local function _ts_inline_string_find(outvar, hay, needle)
  local _p = tostring(hay):find(tostring(needle), 1, true)
  set_var(outvar, tostring(_p and (_p - 1) or -1))
end
return {set=_ts_inline_set_eval, list_len=_ts_inline_list_len, list_get=_ts_inline_list_get, dispatch_list_get=_ts_dispatch_list_get, list_append=_ts_inline_list_append, cond_bin=_cond_bin_inline, truthy=_truthy_inline, val=_val_of, matches=_cond_matches_inline, cond_op_ok=_cond_op_ok, regex_replace=_ts_inline_regex_replace, string_find=_ts_inline_string_find, list_get2=_ts_dispatch_list_get2, gfc=_ts_inline_gfc}
end)()
local function expand_all(s, ctx)
  if type(s) ~= "string" then return s end
  local _xa_t0 = _ep2_on and _now() or 0
  s = expand_vars(s)
  if _ep2_on then _ep2.xvars = (_ep2.xvars or 0) + (_now() - _xa_t0); _xa_t0 = _now() end
  s = expand_genex_in_string(s, ctx)
  if _ep2_on then _ep2.xgenex = (_ep2.xgenex or 0) + (_now() - _xa_t0) end
  return s
end
local function expand_args(args, ctx)
  local out = {}
  for _, a in ipairs(args) do
    local e = expand_all(tostring(a), ctx)
    -- list expansion: a;b -> two args (cmake semantics for unquoted)
    if e:find(";", 1, true) then for item in e:gmatch("[^;]+") do out[#out+1] = item end
    else out[#out+1] = e end
  end
  return out
end

-- ============ command table ============
local commands = {}
local functions = {} -- name(lower) -> {params, body_nodes, is_macro}
local function reg(name, fn) commands[name:lower()] = fn end

local function err(msg) error("cfake: " .. msg, 2) end
local function fatal(msg) error("CMake Error: " .. msg, 2) end

-- set(VAR values... [PARENT_SCOPE]) / set(VAR ... CACHE type doc [FORCE])
reg("set", function(args, ctx)
  if #args == 0 then return end
  local name = args[1]
  do
    local _envname = tostring(name):match("^ENV%{(.+)%}$")
    if _envname then
      S._env_overrides = S._env_overrides or {}
      if args[2] ~= nil then S._env_overrides[_envname] = tostring(args[2]) else S._env_overrides[_envname] = "" end
      return
    end
  end
  local parent = false
  if args[#args] == "PARENT_SCOPE" then parent = true end
  local _last = parent and (#args - 1) or #args
  local is_cache = false; local force = false
  for i = 2, _last do
    if args[i] == "CACHE" then is_cache = true end
    if args[i] == "FORCE" then force = true end
  end
  local rest = {}
  for i = 2, _last do rest[#rest+1] = args[i] end
  if is_cache then
    -- set(VAR val CACHE TYPE "doc" [FORCE]) | set(VAR CACHE TYPE "doc")
    local val = ""
    if rest[1] ~= "CACHE" then
      local _vals = {}
      for _i = 1, #rest do if rest[_i] == "CACHE" then break end; local _cv = tostring(rest[_i]); if _cv ~= "\001EMPTY\001" then _vals[#_vals+1] = _cv end end
      val = table.concat(_vals, ";")
    end
    local ctype, cdoc = "STRING", ""
    for i, a in ipairs(rest) do
      if a == "CACHE" then ctype = rest[i+1] or "STRING"; cdoc = rest[i+2] or "" end
    end
    cache_note(name, ctype, cdoc, "cache")
    if os.getenv("CFAKE_TRACE_TARGETS") and name == "QT_REPO_KNOWN_MODULES" then local _cn9 = S._cur_node; io.stderr:write("TRACE cacheknown-write val=[" .. tostring(val) .. "] force=" .. tostring(force) .. " file=" .. tostring(_cn9 and _cn9.file) .. ":" .. tostring(_cn9 and _cn9.line) .. "\n") end
    local _oldcache = cache_vars[name]
    if cache_vars[name] == nil or force then cache_vars[name] = val end
    -- The normal variable shadows the cache entry only where a
    -- shadow already mirrors the old cache value. Syncing every
    -- scope resurrects stale pre-call shadows over callee
    -- PARENT_SCOPE results (FindQt4 _QT4_FIND_QMAKE recursion).
    -- Sync shadows that mirror the old cache value, except in the
    -- current scope: the _scope_set below sets it directly. Caller
    -- scopes are synced like any other (oracle updates the normal
    -- variable in the calling scope on a CACHE write). The FindQt4
    -- recursion bug was the sync loop resurrecting the pre-call
    -- mirror over a callee PARENT_SCOPE result in the caller scope;
    -- that happens only when the shadow no longer mirrors the old
    -- cache value, which the _sh == _oldcache guard prevents.
    for _si = 1, #scopes - 1 do
      if _scope_has_own(scopes[_si], name) then
        local _sh = scopes[_si][name]
        if _sh == _oldcache then _scope_set(scopes[_si], name, cache_vars[name]) end
      end
    end
    if os.getenv("CFAKE_TRACE_TARGETS") and name == "QT_REPO_KNOWN_MODULES" then io.stderr:write("TRACE cacheknown set val=[" .. tostring(cache_vars[name]) .. "] cur=" .. tostring(cur_dir() and cur_dir().src) .. " nscopes=" .. tostring(#scopes) .. " shadows=" .. tostring((function() local _n = 0; for _si = 1, #scopes do if scopes[_si][name] ~= nil then _n = _n + 1 end end; return _n end)()) .. "\n") end
    _scope_set(cur_scope(), name, cache_vars[name])
    return
  end
  -- Sentinel pieces are unquoted empty expansions. They contribute
  -- no list element, except that a set whose value pieces are all
  -- sentinel or quoted-empty still writes the empty string form a
  -- quoted empty produces. Concretely: drop sentinel pieces. If
  -- nothing remains, the value is empty: an explicit quoted empty
  -- or a lone sentinel sets "", an absent value unsets.
  local vals = {}
  local _has_quoted_empty = false
  local _has_sentinel = false
  for _, _v in ipairs(rest) do
    if _v == "\001EMPTY\001" then
      _has_sentinel = true
    else
      if _v == "" then _has_quoted_empty = true end
      vals[#vals+1] = _v
    end
  end
  -- Upstream: set(VAR <empty-unquoted-expansion>) with no other
  -- pieces UNSETS the normal variable (cache entry stays visible).
  -- Only a quoted empty writes "". Distinguish by sentinel-only:
  -- unquoted expansions arrive as \001EMPTY\001 pieces.
  if #vals == 0 and _has_sentinel and not _has_quoted_empty and #rest > 0 then
    -- Unset the normal variable WITHOUT shadowing a cache entry:
    -- delete the scope field directly so reads fall through to
    -- cache_vars. _UNDEF would shadow the cache value (oracle:
    -- set(VAR ${empty}) leaves the -D cache value visible).
    local _tgt = parent and scopes[_scope_write_index()] or cur_scope()
    _scope_del(_tgt, name)
    return
  end
  if #vals == 0 and (_has_quoted_empty or _has_sentinel) and #rest > 0 then
    vals = {""}
  end
  -- Drop a single leading empty piece that came from a sentinel
  -- joined with a quoted empty: set(v ${empty} "") with empty
  -- unset writes "" not ";". The joined concat below handles the
  -- rest: interior and trailing quoted empties stay.
  if #vals == 0 then
    if parent then _scope_set(scopes[_scope_write_index()], name, _UNDEF)
    else _scope_set(cur_scope(), name, _UNDEF) end
    return
  end
  local joined = table.concat(vals, ";")
  set_var(name, joined, parent)
end)

reg("unset", function(args)
  local name = args[1]
  do
    local _envname = tostring(name):match("^ENV%{(.+)%}$")
    if _envname then
      S._env_overrides = S._env_overrides or {}
      S._env_overrides[_envname] = false
      return
    end
  end
  if args[2] == "CACHE" then
    cache_vars[name] = nil; cache_meta[name] = nil
    -- Upstream unset(VAR CACHE) also removes the normal variable
    -- in the current scope. Enclosing directory shadows go too,
    -- or parents keep reading the stale normal value.
    for _si = 1, #scopes do if _scope_has_own(scopes[_si], name) then _scope_del(scopes[_si], name) end end
    if os.getenv("CFAKE_TRACE_TARGETS") and name == "QT_REPO_KNOWN_MODULES" then io.stderr:write("TRACE unsetcache known cur=" .. tostring(cur_dir() and cur_dir().src) .. "\n") end
    return
  end
  if args[2] == "PARENT_SCOPE" then
    _scope_set(scopes[_scope_write_index()], name, _UNDEF)
    return
  end
  _scope_set(cur_scope(), name, _UNDEF)
end)

reg("option", function(args)
  local name = args[1]; local _doc = args[2] or ""; local def = args[3]
  cache_note(name, "BOOL", _doc, "option")
  if cache_vars[name] == nil then
    if def == nil then cache_vars[name] = "OFF"
    else cache_vars[name] = tostring(def) end
  end
  -- option defines only the cache entry; reads fall back to cache
end)

reg("cmake_dependent_option", function(args)
  local name = args[1]; local _doc = args[2] or ""; local def = args[3] or "OFF"; local conds = args[4] or ""
  cache_note(name, "BOOL", _doc, "dependent", conds)
  -- conds is a single arg like "BUILD_TESTING;FOO" actually passed as one quoted? In practice: cmake_dependent_option(NAME "doc" ON "COND1;COND2" OFF)
  local cond_list = args[#args-1] or conds  -- second last is condition string, last is force value
  local force_val = args[#args]
  local ok = true
  -- Condition is a full if() expression: "NOT X", "X AND Y", "X OR Y".
  -- Evaluate it with the normal condition evaluator instead of a bare
  -- variable truthiness loop (which misread "NOT CMAKE_USE_SYSTEM_LIBARCHIVE"
  -- as a variable named "NOT ...").
  do
    local _ctoks = {}
    for _ct in tostring(cond_list):gmatch("[^;%s]+") do _ctoks[#_ctoks+1] = _ct end
    local _cexpr = {}
    for i, _ct in ipairs(_ctoks) do
      local _up = _ct:upper()
      if _up == "NOT" or _up == "AND" or _up == "OR" or _ct == "(" or _ct == ")" then _cexpr[#_cexpr+1] = _ct
      else _cexpr[#_cexpr+1] = _ct end
    end
    local _okc, _res = pcall(eval_condition, _cexpr, nil)
    if _okc then ok = _res and true or false else ok = false end
    if os.getenv("CFAKE_DEBUG_DEPOPT") then io.stderr:write("DEPOPT name=" .. tostring(name) .. " cond=[" .. tostring(cond_list) .. "] toks=" .. #_cexpr .. " ok=" .. tostring(ok) .. " def=[" .. tostring(def) .. "] force=[" .. tostring(force_val) .. "] cache=[" .. tostring(cache_vars[name]) .. "]\n") end
  end
  if cache_vars[name] == nil then
    if ok then cache_vars[name] = tostring(def) else cache_vars[name] = tostring(force_val) end
  end
  if not ok then _scope_set(cur_scope(), name, tostring(force_val)) end
end)

-- cmake_parse_arguments(<prefix> "<opts>" "<one>" "<multi>" args...)
-- Sets <prefix>_<OPT>=TRUE, <prefix>_<ONE>=value, <prefix>_<MULTI>=a;b,
-- <prefix>_UNPARSED_ARGUMENTS, <prefix>_KEYWORDS_MISSING_VALUES.
reg("cmake_parse_arguments", function(args, node)
  local prefix, optlist, onelist, multilist, values
  local function cpa_error(msg, warn)
    local _cn = node or S._cur_node
    local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
    local _txt = "CMake " .. (warn and "Warning" or "Error") .. " at " .. _loc .. " (cmake_parse_arguments):\n  " .. msg
    local _frames = {}
    if S._call_stack then
      for _i = #S._call_stack, 1, -1 do
        local _f = S._call_stack[_i]
        _frames[#_frames+1] = "  " .. basename(tostring(_f.file)) .. ":" .. tostring(_f.line) .. " (" .. tostring(_f.orig) .. ")"
      end
    end
    if S._include_stack then
      for _i = #S._include_stack, 1, -1 do
        local _f = S._include_stack[_i]
        _frames[#_frames+1] = "  " .. basename(tostring(_f.file)) .. ":" .. tostring(_f.line) .. " (include)"
      end
    end
    if #_frames > 0 then _txt = _txt .. "\nCall Stack (most recent call first):\n" .. table.concat(_frames, "\n") end
    io.stderr:write(_txt .. "\n\n")
    if not warn then S.send_error = true end
    return false
  end
  if tostring(args[1] or ""):upper() == "PARSE_ARGV" then
    if #args ~= 6 then
      if #args >= 2 then
        local _idx0 = tostring(args[2] or "")
        if not _idx0:match("^%d+$") then cpa_error("PARSE_ARGV index '" .. _idx0 .. "' is not an unsigned integer"); return end
      end
      cpa_error("PARSE_ARGV must be called with exactly 6 arguments."); return
    end
    do
      local _idx0 = tostring(args[2] or "")
      if not _idx0:match("^%d+$") then cpa_error("PARSE_ARGV index '" .. _idx0 .. "' is not an unsigned integer"); return end
      if not (S._argv_stack and #S._argv_stack > 0) then
        local _argc = get_var("ARGC")
        if _argc == nil or not tostring(_argc):match("^%d+$") then
          cpa_error("PARSE_ARGV called with ARGC='" .. tostring(_argc or "") .. "' that is not an unsigned integer"); return
        end
        if get_var("ARGV" .. _idx0) == nil and tonumber(_argc) > tonumber(_idx0) then
          cpa_error("PARSE_ARGV called with ARGV" .. _idx0 .. " not set"); return
        end
      end
    end
    local n0 = tonumber(args[2]) or 0
    prefix = tostring(args[3] or "ARG")
    optlist = tostring(args[4] or "")
    onelist = tostring(args[5] or "")
    multilist = tostring(args[6] or "")
    values = {}
    local _frame = S._argv_stack and S._argv_stack[#S._argv_stack]
    if _frame then
      for k = n0 + 1, _frame.argc do values[#values+1] = _frame.argv[k] end
    else
      for k = n0, 63 do
        local _av = get_var("ARGV" .. k)
        if _av == nil then break end
        values[#values+1] = _av
      end
    end
  else
    prefix = tostring(args[1] or "ARG")
    optlist = tostring(args[2] or "")
    onelist = tostring(args[3] or "")
    multilist = tostring(args[4] or "")
    values = {}
    for _i = 5, #args do
      local _av = tostring(args[_i])
      if _av == "" then values[#values+1] = ""
      else for _, _part in ipairs(list_of(_av)) do values[#values+1] = _part end end
    end
  end
  local _ckey = optlist .. "\0" .. onelist .. "\0" .. multilist
  local _cset = S._cpa_sets and S._cpa_sets[_ckey]
  local opts, one, multi
  local _dup_kw = nil
  if _cset then
    opts, one, multi = _cset[1], _cset[2], _cset[3]
    _dup_kw = _cset[4]
  else
    opts = {}
    for _, x in ipairs(list_of(optlist)) do opts[x] = true end
    one = {}
    for _, x in ipairs(list_of(onelist)) do one[x] = true end
    multi = {}
    for _, x in ipairs(list_of(multilist)) do multi[x] = true end
    local _seen_kw = {}
    for _, _kw in ipairs(list_of(optlist)) do if _seen_kw[_kw] then _dup_kw = _kw; break end; _seen_kw[_kw] = true end
    if _dup_kw == nil then for _, _kw in ipairs(list_of(onelist)) do if _seen_kw[_kw] then _dup_kw = _kw; break end; _seen_kw[_kw] = true end end
    if _dup_kw == nil then for _, _kw in ipairs(list_of(multilist)) do if _seen_kw[_kw] then _dup_kw = _kw; break end; _seen_kw[_kw] = true end end
    S._cpa_sets = S._cpa_sets or {}
    S._cpa_sets[_ckey] = {opts, one, multi, _dup_kw}
  end
  if tostring(args[1] or ""):upper() ~= "PARSE_ARGV" and #args < 4 then
    cpa_error("cmake_parse_arguments must be called with at least 4 arguments."); return
  end
  if _dup_kw ~= nil then cpa_error("keyword defined more than once: " .. _dup_kw, true) end
  if os.getenv("CFAKE_DEBUG_CPAARG") and (prefix == "arg" or prefix == "ARG") then
    io.stderr:write("DBG CPA arg values=[" .. table.concat(values, "|") .. "] opts=[" .. optlist:gsub(";", "|") .. "] one=[" .. onelist:gsub(";", "|") .. "] multi=[" .. multilist:gsub(";", "|") .. "]\n")
  end
  if #values == 0 then
    local _csc0 = cur_scope()
    for k in pairs(opts) do _scope_set(_csc0, prefix .. "_" .. k, "FALSE") end
    for k in pairs(one) do
      if S._ever_written[prefix .. "_" .. k] and get_var(prefix .. "_" .. k) ~= nil then _scope_set(_csc0, prefix .. "_" .. k, _UNDEF) end
    end
    for k in pairs(multi) do
      if S._ever_written[prefix .. "_" .. k] and get_var(prefix .. "_" .. k) ~= nil then _scope_set(_csc0, prefix .. "_" .. k, _UNDEF) end
    end
    if S._ever_written[prefix .. "_UNPARSED_ARGUMENTS"] and get_var(prefix .. "_UNPARSED_ARGUMENTS") ~= nil then _scope_set(_csc0, prefix .. "_UNPARSED_ARGUMENTS", _UNDEF) end
    if S._ever_written[prefix .. "_KEYWORDS_MISSING_VALUES"] and get_var(prefix .. "_KEYWORDS_MISSING_VALUES") ~= nil then _scope_set(_csc0, prefix .. "_KEYWORDS_MISSING_VALUES", _UNDEF) end
    return
  end
  local optstate, onestate, multistate = {}, {}, {}
  local unparsed, missing = {}, {}
  local i = 1
  local cur = nil
  while i <= #values do
    local a = tostring(values[i])
    if opts[a] then
      optstate[a] = "TRUE"; cur = nil; i = i + 1
    elseif one[a] then
      if values[i+1] ~= nil and not opts[tostring(values[i+1])] and not one[tostring(values[i+1])] and not multi[tostring(values[i+1])] then
        onestate[a] = tostring(values[i+1]); i = i + 2
      else
        missing[#missing+1] = a; i = i + 1
      end
      cur = nil
    elseif multi[a] then
      cur = a; multistate[a] = multistate[a] or {}; i = i + 1
      if values[i] == nil or opts[tostring(values[i])] or one[tostring(values[i])] or multi[tostring(values[i])] then
        if multistate[a] and #multistate[a] == 0 then missing[#missing+1] = a; multistate[a] = nil; cur = nil end
      end
    elseif cur then
      -- Empty elements in a multi-value list are dropped (upstream).
      if a ~= "" then multistate[cur][#multistate[cur]+1] = a end
      i = i + 1
    else
      if a ~= "" then unparsed[#unparsed+1] = a end
      i = i + 1
    end
  end
  do
    local _csc = cur_scope()
    local function _cpa_write(name, value) _scope_set(_csc, name, value) end
    local function _cpa_undef(name)
      -- Shadow write only when a value is currently visible.
      -- Visible here means defined in an enclosing scope at a
      -- sequence the current scope can see, or already in this
      -- scope. get_var answers exactly that question.
      if S._ever_written[name] and get_var(name) ~= nil then _scope_set(_csc, name, _UNDEF) end
    end
    for k in pairs(opts) do _cpa_write(prefix .. "_" .. k, optstate[k] or "FALSE") end
    for k in pairs(one) do if onestate[k] ~= nil then _cpa_write(prefix .. "_" .. k, onestate[k]) else _cpa_undef(prefix .. "_" .. k) end end
    for k in pairs(multi) do if multistate[k] ~= nil then _cpa_write(prefix .. "_" .. k, join_list(multistate[k])) else _cpa_undef(prefix .. "_" .. k) end end
    if #unparsed > 0 then _cpa_write(prefix .. "_UNPARSED_ARGUMENTS", join_list(unparsed)) else _cpa_undef(prefix .. "_UNPARSED_ARGUMENTS") end
    if #missing > 0 then _cpa_write(prefix .. "_KEYWORDS_MISSING_VALUES", join_list(missing)) else _cpa_undef(prefix .. "_KEYWORDS_MISSING_VALUES") end
  end
  if os.getenv("CFAKE_TRACE_TARGETS") and prefix == "arg" then io.stderr:write("TRACECPA values=[" .. table.concat(values, "|") .. "] unparsed=[" .. table.concat(unparsed, "|") .. "] opts=" .. tostring(optstate.MODULE_NAME or optstate.PACKAGE_BASE_NAME or "") .. " one=" .. tostring(onestate.MODULE_NAME or onestate.PACKAGE_BASE_NAME or "") .. "\n") end
end)
-- FeatureSummary commands (normally from include(FeatureSummary); ECM docs call them bare)
reg("add_feature_info", function(args) end)
reg("set_package_properties", function(args) end)
reg("feature_summary", function(args) end)
reg("set_feature_info", function(args) end)
reg("print_enabled_features", function(args) end)
reg("print_disabled_features", function(args) end)
-- generate_export_header(target [BASE_NAME n] [EXPORT_FILE_NAME f] [EXPORT_MACRO_NAME m]
--   [DEFINE_NO_DEPRECATED] [PREFIX_NAME p])
-- Writes an export header defining <PREFIX>_<BASE>_EXPORT etc. (visibility macros).
reg("generate_export_header", function(args)
  local tname = args[1]
  local base, file, macro_name, prefix = nil, nil, nil, ""
  local i = 2
  while i <= #args do
    if args[i] == "BASE_NAME" then base = args[i+1]; i = i + 2
    elseif args[i] == "EXPORT_FILE_NAME" then file = args[i+1]; i = i + 2
    elseif args[i] == "EXPORT_MACRO_NAME" then macro_name = args[i+1]; i = i + 2
    elseif args[i] == "PREFIX_NAME" then prefix = args[i+1] or ""; i = i + 2
    else i = i + 1 end
  end
  local t = targets[resolve_target(tname)]
  if not t then return end
  if not base then base = (t.props.OUTPUT_NAME or tname):upper() end
  base = tostring(base):upper()
  local pfx = tostring(prefix)
  if pfx ~= "" then pfx = pfx:upper() .. "_" end
  if not macro_name then macro_name = pfx .. base .. "_EXPORT" end
  if not file then file = cur_dir().bin .. "/" .. tostring(base):lower() .. "_export.h" end
  if file:sub(1,1) ~= "/" then file = cur_dir().bin .. "/" .. file end
  -- Build-side export symbol: the compile flag is -D<DEFINE_SYMBOL>,
  -- defaulting to the target name plus _EXPORTS. The header condition
  -- must use the same spelling, not the BASE_NAME macro prefix.
  local _exp_cond = t.props.DEFINE_SYMBOL
  if _exp_cond == nil or _exp_cond == "" then
    _exp_cond = tostring(t.name):gsub("[^%w_]", "_") .. "_EXPORTS"
  end
  _exp_cond = tostring(_exp_cond)
  local guard = pfx .. base .. "_EXPORT_H"
  local noexp = pfx .. base .. "_NO_EXPORT"
  local dep = pfx .. base .. "_DEPRECATED"
  local depexp = pfx .. base .. "_DEPRECATED_EXPORT"
  local depnoexp = pfx .. base .. "_DEPRECATED_NO_EXPORT"
  local lines = {
    "#ifndef " .. guard, "#define " .. guard, "",
    "#ifdef " .. base .. "_STATIC_DEFINE",
    "#  define " .. macro_name,
    "#  define " .. noexp,
    "#elif defined(" .. _exp_cond .. ")",
    "#  if defined(_MSC_VER)",
    "#    define " .. macro_name .. " __declspec(dllexport)",
    "#    define " .. noexp,
    "#  else",
    "#    define " .. macro_name .. " __attribute__((visibility(\"default\")))",
    "#    define " .. noexp .. " __attribute__((visibility(\"hidden\")))",
    "#  endif",
    "#else",
    "#  if defined(_MSC_VER)",
    "#    define " .. macro_name .. " __declspec(dllimport)",
    "#    define " .. noexp,
    "#  else",
    "#    define " .. macro_name,
    "#    define " .. noexp .. " __attribute__((visibility(\"hidden\")))",
    "#  endif",
    "#endif", "",
    "#ifndef " .. dep,
    "#  define " .. dep .. " __attribute__((__deprecated__))",
    "#endif", "",
    "#ifndef " .. depexp,
    "#  define " .. depexp .. " " .. dep .. " " .. macro_name,
    "#endif", "",
    "#ifndef " .. depnoexp,
    "#  define " .. depnoexp .. " " .. dep .. " " .. noexp,
    "#endif", "",
    "#endif /* " .. guard .. " */", ""
  }
  do
    local _dir = dirname(file)
    if _dir ~= "." then local _h = io.popen("mkdir -p -- '" .. _dir:gsub("'", "'\\''") .. "'"); if _h then _h:close() end end
    local _f = io.open(file, "w"); if _f then _f:write(table.concat(lines, "\n")); _f:close() end
  end
  -- Upstream GenerateExportHeader only configures the header file; it
  -- does not append it to the target's sources or include directories.
  gen_headers[#gen_headers+1] = file
end)
reg("externalproject_add", function(args)
  if repl_download_allowed() then
    -- With downloads allowed, fall back to the generic -P/custom-command
    -- path: register a no-op target so configure succeeds. Full
    -- ExternalProject emulation stays out of scope.
    io.stderr:write("cfake: warning: ExternalProject_Add with CFAKE_ALLOW_NETWORK=ON uses a no-op target (download not emulated)\n")
    return
  end
  fatal("ExternalProject_Add needs a build-time download; cfake never downloads during build (set CFAKE_ALLOW_NETWORK=ON to permit configure)")
end)
reg("find_package_message", function(args)
  local name = tostring(args[1] or "")
  local details = tostring(args[2] or "")
  local found = args[3]
  if truthy(found) then io.stdout:write("-- " .. details .. "\n") end
end)
-- check_required_components(<pkg>): from CMakePackageConfigHelpers; validates
-- <pkg>_FIND_COMPONENTS against <pkg>_<comp>_FOUND. Ours: accept, set FOUND.
reg("check_required_components", function(args)
  local pkg = tostring(args[1] or "")
  local up = pkg:upper()
  local comps = list_of(get_var(up .. "_FIND_COMPONENTS") or "")
  for _, c in ipairs(comps) do
    local cf = get_var(up .. "_" .. c:upper() .. "_FOUND")
    if cf == nil then _scope_set(cur_scope(), up .. "_" .. c:upper() .. "_FOUND", get_var(up .. "_FOUND") or "FALSE") end
  end
end)
-- FLEX_TARGET(name input output [COMPILE_FLAGS flags] [OPTIONS ...] [DEFINES ...])
-- BISON_TARGET(name input output [COMPILE_FLAGS flags] [DEFINES ...] [OPTIONS ...])
-- ADD_FLEX_BISON_DEPENDENCY(scanner parser): parser header dep (recorded, no-op ordering:
-- scanner compile already depends on parser outputs via generated-source rules).
reg("flex_target", function(args)
  local name, input, output = args[1], args[2], args[3]
  local flex = get_var("FLEX_EXECUTABLE") or "flex"
  local flags = ""
  for i = 4, #args do if args[i] == "COMPILE_FLAGS" then flags = tostring(args[i+1] or ""); end end
  local outp = output
  if outp:sub(1,1) ~= "/" then outp = cur_dir().bin .. "/" .. outp end
  local inp = input
  if inp:sub(1,1) ~= "/" then inp = cur_dir().src .. "/" .. inp end
  if not file_exists(inp) and file_exists(cur_dir().src .. "/" .. tostring(input)) then inp = cur_dir().src .. "/" .. tostring(input) end
  local _fc = {flex}
  if flags ~= "" then _fc[#_fc+1] = flags end
  _fc[#_fc+1] = "-o"; _fc[#_fc+1] = outp; _fc[#_fc+1] = inp
  customs[#customs+1] = {kind = "output", outputs = {outp}, byproducts = {}, depends = {inp}, command = _fc, dir = cur_dir()}
  set_var("FLEX_" .. tostring(name) .. "_OUTPUTS", outp)
  set_var("FLEX_" .. tostring(name) .. "_INPUT", inp)
  set_var("FLEX_" .. tostring(name) .. "_COMPILE_DEFINITIONS", "")
end)
reg("bison_target", function(args)
  local name, input, output = args[1], args[2], args[3]
  local bison = get_var("BISON_EXECUTABLE") or "bison"
  local flags = ""
  for i = 4, #args do if args[i] == "COMPILE_FLAGS" then flags = tostring(args[i+1] or ""); end end
  local outp = output
  if outp:sub(1,1) ~= "/" then outp = cur_dir().bin .. "/" .. outp end
  local inp = input
  if inp:sub(1,1) ~= "/" then inp = cur_dir().src .. "/" .. inp end
  if not file_exists(inp) and file_exists(cur_dir().src .. "/" .. tostring(input)) then inp = cur_dir().src .. "/" .. tostring(input) end
  local hdr = outp:gsub("%.cpp$", ".hpp")
  local cc = {bison, "-d", "-o", outp}
  if flags ~= "" then cc[#cc+1] = flags end
  cc[#cc+1] = inp
  customs[#customs+1] = {kind = "output", outputs = {outp, hdr}, byproducts = {}, depends = {inp}, command = cc, dir = cur_dir()}
  set_var("BISON_" .. tostring(name) .. "_OUTPUTS", outp .. ";" .. hdr)
  set_var("BISON_" .. tostring(name) .. "_INPUT", inp)
  set_var("BISON_" .. tostring(name) .. "_COMPILE_DEFINITIONS", "")
end)
reg("add_flex_bison_dependency", function(args) end)
reg("cmake_minimum_required", function(args)
  for i, a in ipairs(args) do
    if tostring(a):upper() == "VERSION" and args[i+1] then
      local _v = tostring(args[i+1])
      S._min_version = _v:match("^([0-9]+%.[0-9]+)")
      S._policy_version = _v:match("%.%.%.([0-9]+%.[0-9]+)") or S._min_version
    end
  end
end)
-- cmake_initialize_per_config_variable(<var> <doc>): create cache var
-- plus per-config _DEBUG/_RELEASE/... variants seeded from it.
reg("cmake_initialize_per_config_variable", function(args)
  local varname = tostring(args[1] or "")
  if varname == "" then return end
  local doc = tostring(args[2] or "")
  local base = cache_vars[varname]
  if base == nil then base = get_var(varname) or "" end
  cache_note(varname, "STRING", doc, "cache")
  if cache_vars[varname] == nil then cache_vars[varname] = base end
  for _, cfg in ipairs({"DEBUG", "RELEASE", "RELWITHDEBINFO", "MINSIZEREL"}) do
    local cv = varname .. "_" .. cfg
    cache_note(cv, "STRING", doc, "cache")
    if cache_vars[cv] == nil then cache_vars[cv] = base end
  end
end)
reg("cmake_policy", function(args)
  local sub = tostring(args[1] or ""):upper()
  if sub == "VERSION" then
    local _ver = tostring(args[2] or "")
    local _minp = _ver:match("^([0-9]+%.[0-9]+)")
    S._min_version = _minp or _ver
    S._policy_version = _ver:match("%.%.%.([0-9]+%.[0-9]+)") or S._min_version
    local _ma = {tostring(_minp or _ver):match("^(%d+)%.(%d+)")}
    local _mv = (tonumber(_ma[1]) or 0) * 1000 + (tonumber(_ma[2]) or 0)
    if _mv < 3010 then
      local _cn = S._cur_node
      local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
      local _txt = "CMake Deprecation Warning at " .. _loc .. " (cmake_policy):\n  Compatibility with CMake < 3.10 will be removed from a future version of\n  CMake.\n\n  Update the VERSION argument <min> value.  Or, use the <min>...<max> syntax\n  to tell CMake that the project requires at least <min> but has been updated\n  to work with policies introduced by <max> or earlier."
      local _inc = S._include_stack and S._include_stack[#S._include_stack]
      if _inc then _txt = _txt .. "\nCall Stack (most recent call first):\n  " .. basename(tostring(_inc.file)) .. ":" .. tostring(_inc.line) .. " (include)" end
      io.stderr:write(_txt .. "\n")
    end
  elseif sub == "SET" then
    local pol = tostring(args[2] or "")
    local val = tostring(args[3] or ""):upper()
    if pol ~= "" and (val == "OLD" or val == "NEW") then
      policy_states[pol] = val
      if pol == "CMP0124" and val == "OLD" then
        local _cn = S._cur_node
        local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
        local _txt = "CMake Deprecation Warning at " .. _loc .. " (cmake_policy):\n  The OLD behavior for policy CMP0124 will be removed from a future version\n  of CMake.\n\n  The cmake-policies(7) manual explains that the OLD behaviors of all\n  policies are deprecated and that a policy should be set to OLD only under\n  specific short-term circumstances.  Projects should be ported to the NEW\n  behavior and not rely on setting a policy to OLD."
        local _inc = S._include_stack and S._include_stack[#S._include_stack]
        if _inc then _txt = _txt .. "\nCall Stack (most recent call first):\n  " .. basename(tostring(_inc.file)) .. ":" .. tostring(_inc.line) .. " (include)" end
        io.stderr:write(_txt .. "\n")
      end
    end
  elseif sub == "GET" then
    local outvar = args[3]
    if outvar then
      local v = policy_states[args[2]]
      if v == nil then v = policy_old(args[2]) and "OLD" or "NEW" end
      _scope_set(cur_scope(), outvar, v)
    end
  elseif sub == "PUSH" then
    local snap = {}
    for k, v in pairs(policy_states) do snap[k] = v end
    S._policy_stack = S._policy_stack or {}
    S._policy_stack[#S._policy_stack + 1] = snap
  elseif sub == "POP" then
    local st = S._policy_stack
    if st and #st > 0 then policy_states = st[#st]; st[#st] = nil end
  end
end)
reg("include_guard", function(args)
  local scope = "DIRECTORY"
  for _, a in ipairs(args) do
    local ua = tostring(a):upper()
    if ua == "GLOBAL" or ua == "DIRECTORY" then scope = ua end
  end
  local f = get_var("CMAKE_CURRENT_LIST_FILE") or (S._cur_node and S._cur_node.file) or ""
  local key
  if scope == "GLOBAL" then key = "GLOBAL:" .. tostring(f)
  else key = "DIR:" .. tostring(get_var("CMAKE_CURRENT_SOURCE_DIR") or f) .. ":" .. tostring(f) end
  S._include_guard_seen = S._include_guard_seen or {}
  if S._include_guard_seen[key] then error("__RETURN__") end
  S._include_guard_seen[key] = true
end)

reg("message", function(args)
  local mode = args[1] or ""
  local modes = {STATUS=1, WARNING=1, AUTHOR_WARNING=1, SEND_ERROR=1, FATAL_ERROR=1, DEPRECATION=1, NOTICE=1, VERBOSE=1, DEBUG=1, TRACE=1}
  local text = ""
  local start = 1
  if modes[mode] then start = 2 end
  local parts = {}
  for i = start, #args do parts[#parts+1] = tostring(args[i]) end
  text = table.concat(parts, "")
  local prefix = S.project_name or "cfake"
  local _indent = ""
  do local _il = list_of(get_var("CMAKE_MESSAGE_INDENT")); _indent = table.concat(_il, "") end
  if mode == "FATAL_ERROR" then
    if os.getenv("CFAKE_DEBUG_TARGETS") and text:find("already defined", 1, true) then
      for _, _vn in ipairs({"_cmake_targets_defined", "_cmake_expected_targets", "targets_defined", "expected_targets", "_targets_not_defined", "arg_TARGETS", "arg_NAMESPACE"}) do
        io.stderr:write("DBG " .. _vn .. "=[" .. tostring(get_var(_vn) or "<undef>") .. "]\n")
      end
    end
    fatal(text)
  elseif mode == "SEND_ERROR" then io.stderr:write("CMake Error: " .. _indent .. text .. "\n"); S.send_error = true
  elseif mode == "WARNING" then io.stderr:write("CMake Warning: " .. _indent .. text .. "\n")
  elseif mode == "STATUS" then io.stdout:write("-- " .. _indent .. text .. "\n")
  elseif mode == "VERBOSE" or mode == "DEBUG" or mode == "TRACE" then
    if truthy(get_var("CMAKE_VERBOSE_MAKEFILE")) or mode ~= "VERBOSE" then io.stdout:write("-- " .. _indent .. text .. "\n") end
  else io.stderr:write(_indent .. text .. "\n") end
end)

-- conditions: if() expression evaluator over expanded args

local function ere_to_lua(pat)
  local src = tostring(pat)
  local out = {}
  local in_class = false
  local i = 1
  while i <= #src do
    local c = src:sub(i, i)
    if c == "\\" and i < #src then
      local n = src:sub(i + 1, i + 1)
      if n == "d" then out[#out+1] = "%d"
      elseif n == "w" then out[#out+1] = "%w"
      elseif n == "s" then out[#out+1] = "%s"
      elseif n == "n" then out[#out+1] = "\n"
      elseif n == "t" then out[#out+1] = "\t"
      elseif n == "r" then out[#out+1] = "\r"
      elseif n:match("[%(%)%.%+%-%*%?%[%]%^%$%%]") then out[#out+1] = "%" .. n
      else out[#out+1] = n end
      i = i + 2
    elseif c == "%" then
      out[#out+1] = "%%"; i = i + 1
    elseif c == "[" and not in_class then
      in_class = true; out[#out+1] = c; i = i + 1
      -- Lua classes: ']' as first member is literal; '^' negates; '[.' '[='
      -- collating classes pass through approximately. A '[' inside a class
      -- is literal in ERE but opens a nested set in Lua patterns, so escape
      -- inner '[' unless it starts a collating sequence.
      if src:sub(i, i) == "^" then out[#out+1] = "^"; i = i + 1 end
      if src:sub(i, i) == "]" then out[#out+1] = "%]"; i = i + 1 end
    elseif c == "[" and in_class then
      out[#out+1] = "%["; i = i + 1
    elseif c == "]" and in_class then
      in_class = false; out[#out+1] = c; i = i + 1
    elseif c == "-" and not in_class then
      out[#out+1] = "%-"; i = i + 1
    else
      out[#out+1] = c; i = i + 1
    end
  end
  return table.concat(out)
end

local function ere_expand_alts(pat)
  pat = tostring(pat)
  -- find first group with top-level alternation
  local i = 1
  while i <= #pat do
    local c = pat:sub(i, i)
    if c == "\\" then i = i + 1
    elseif c == "(" then
      local depth, j = 0, i
      while j <= #pat do
        local cj = pat:sub(j, j)
        if cj == "\\" then j = j + 1
        elseif cj == "(" then depth = depth + 1
        elseif cj == ")" then depth = depth - 1; if depth == 0 then break end end
        j = j + 1
      end
      local inner = pat:sub(i + 1, j - 1)
      -- split inner on top-level |
      local branches, cur, d2, esc, incl = {}, "", 0, false, false
      for k = 1, #inner do
        local ck = inner:sub(k, k)
        if esc then cur = cur .. ck; esc = false
        elseif ck == "\\" then cur = cur .. ck; esc = true
        elseif ck == "[" then incl = true; cur = cur .. ck
        elseif ck == "]" then incl = false; cur = cur .. ck
        elseif ck == "(" and not incl then d2 = d2 + 1; cur = cur .. ck
        elseif ck == ")" and not incl then d2 = d2 - 1; cur = cur .. ck
        elseif ck == "|" and d2 == 0 and not incl then branches[#branches+1] = cur; cur = ""
        else cur = cur .. ck end
      end
      branches[#branches+1] = cur
      if #branches > 1 then
        local out = {}
        local pre = pat:sub(1, i - 1)
        local suf = pat:sub(j + 1)
        for _, br in ipairs(branches) do
          for _, e in ipairs(ere_expand_alts(pre .. "(" .. br .. ")" .. suf)) do out[#out+1] = e end
          for _, e in ipairs(ere_expand_alts(pre .. br .. suf)) do out[#out+1] = e end
        end
        return out
      end
      i = j
    end
    i = i + 1
  end
  return {pat}
end
ere_find = function(s, pat, want_caps)
  s = tostring(s); pat = tostring(pat)
  if want_caps == nil then want_caps = true end
  if repl.ere_find then
    local matched, a, b, cap0, c1, c2, c3, c4, c5, c6, c7, c8, c9 = repl.ere_find(s, pat, 1)
    if matched then
      if want_caps then
        set_var("CMAKE_MATCH_0", cap0 or "")
        local caps = {c1, c2, c3, c4, c5, c6, c7, c8, c9}
        for ci = 1, 9 do set_var("CMAKE_MATCH_" .. ci, caps[ci] or "") end
      end
      return true
    end
    if not want_caps then return false end
  else
    -- fallback: no C engine linked; use the Lua pattern translation
    local lp = ere_to_lua(pat)
    local ok, a2, b2 = pcall(function() return s:find(lp) end)
    if ok and a2 then
      if want_caps then
        local caps = { s:match(lp) }
        set_var("CMAKE_MATCH_0", s:sub(a2, b2))
        for ci = 1, 9 do set_var("CMAKE_MATCH_" .. ci, caps[ci] or "") end
      end
      return true
    end
    if not want_caps then return false end
  end
  set_var("CMAKE_MATCH_0", "")
  for ci = 1, 10 do set_var("CMAKE_MATCH_" .. ci, "") end
  return false
end
S.ere_find = ere_find
ere_replace_all = function(s, pat, replacement)
  s = tostring(s); pat = tostring(pat); replacement = tostring(replacement)
  if repl.ere_replace then
    return repl.ere_replace(s, pat, replacement)
  end
  -- fallback: Lua pattern gsub with \1..\9 expansion
  local lp = ere_to_lua(pat)
  local ok, res = pcall(function()
    return (s:gsub(lp, function(...)
      local caps = {...}
      local whole = caps[1]
      local out = replacement
      for gi = 9, 1, -1 do
        out = out:gsub("\\" .. gi, function() return tostring(caps[gi + 1] or "") end)
      end
      out = out:gsub("\\0", function() return tostring(whole or "") end)
      return out
    end))
  end)
  if ok then return res end
  return s
end
S.ere_replace_all = ere_replace_all

local _IF_BINOPS = {EQUAL=1, LESS=1, GREATER=1, STREQUAL=1, MATCHES=1, STRGREATER=1, STRLESS=1, STRGREATER_EQUAL=1, STRLESS_EQUAL=1, IN=1, IS_NEWER_THAN=1, VERSION_LESS=1, VERSION_GREATER=1, VERSION_EQUAL=1, VERSION_GREATER_EQUAL=1, VERSION_LESS_EQUAL=1, LESS_EQUAL=1, GREATER_EQUAL=1}
local _IF_GUARD = {EQUAL=1, LESS=1, GREATER=1, STREQUAL=1, MATCHES=1, STRGREATER=1, STRLESS=1, STRGREATER_EQUAL=1, STRLESS_EQUAL=1, VERSION_LESS=1, VERSION_GREATER=1, VERSION_EQUAL=1, LESS_EQUAL=1, GREATER_EQUAL=1, VERSION_LESS_EQUAL=1, VERSION_GREATER_EQUAL=1, IS_NEWER_THAN=1, IN_LIST=1}
eval_condition = function(args, qflags)
  -- args already expanded strings (but genex not expanded except contexts)
  if #args == 0 then return false end
  -- Oracle if() lexer splits attached parens: "(a)" lexes as three
  -- tokens even without spaces. Split leading/trailing parens of
  -- unquoted args so group parsing sees clean tokens. Quoted args and
  -- bracket args keep their text. Parens inside quoted text stay.
  do
    local _na = {}; local _nq = {}
    for _i = 1, #args do
      local _a = args[_i]
      local _q = qflags and qflags[_i] or false
      if not _q and type(_a) == "string" and (_a:find("(", 1, true) or _a:find(")", 1, true)) and _a ~= "(" and _a ~= ")" then
        local _pre = 0
        while _a:sub(_pre + 1, _pre + 1) == "(" do _pre = _pre + 1 end
        local _suf = 0
        while _a:sub(#_a - _suf, #_a - _suf) == ")" and _pre + _suf < #_a do _suf = _suf + 1 end
        if _pre > 0 or _suf > 0 then
          for _k = 1, _pre do _na[#_na+1] = "("; _nq[#_nq+1] = false end
          local _mid = _a:sub(_pre + 1, #_a - _suf)
          if _mid ~= "" then _na[#_na+1] = _mid; _nq[#_nq+1] = _q end
          for _k = 1, _suf do _na[#_na+1] = ")"; _nq[#_nq+1] = false end
        else
          _na[#_na+1] = _a; _nq[#_nq+1] = _q
        end
      else
        _na[#_na+1] = _a; _nq[#_nq+1] = _q
      end
    end
    args = _na; qflags = _nq
  end
  local pos = 1
  local function peek() return args[pos] end
  local function nextarg() local a = args[pos]; pos = pos + 1; return a end
  local parse_expr
  local function _deref(x)
    local _xs = tostring(x)
    if _xs == "" or _xs:find("[/\\; ]", 1, false) or _xs:find(";", 1, true) or _xs:sub(1,1) == "/" or _xs:sub(1,1) == "-" or _xs:sub(1,1) == '"' then return _xs end
    if _xs:find("^%d+$") then return _xs end
    local _up = _xs:upper()
    if _up == "TRUE" or _up == "FALSE" or _up == "ON" or _up == "OFF" or _up == "YES" or _up == "NO" or _up == "NOTFOUND" then
      local _cv = get_var(_xs)
      if _cv == nil then return _xs end
      return tostring(_cv)
    end
    local v = get_var(_xs)
    return tostring(v ~= nil and v or _xs)
  end
  local function parse_primary()
    local tok = nextarg()
    local tok_idx = pos - 1
    local tok_quoted = qflags and qflags[tok_idx] or false
    if tok == nil then return false end
    if tok == "(" and not tok_quoted then
      local v = parse_expr()
      if peek() == ")" then nextarg()
      else
        local _cn3 = S._cur_node
        local _qa3 = {}
        for _i = 1, #args do _qa3[#_qa3+1] = '"' .. tostring(args[_i]) .. '"' end
        local _loc3 = _cn3 and (basename(tostring(_cn3.file)) .. ":" .. tostring(_cn3.line)) or "unknown:0"
        local _cmd3 = _cn3 and tostring(_cn3.orig or "if"):lower() or "if"
        error("CMake Error at " .. _loc3 .. " (" .. _cmd3 .. "):\n  if given arguments:\n\n    " .. table.concat(_qa3, " ") .. "\n\n  mismatched parenthesis in condition", 0)
      end
      return v
    end
    local up = tostring(tok):upper()
    -- Missing LHS: binary operator first evaluates false and consumes its operand (CMake incomplete-MATCHES behavior).
    -- A quoted token is a value, never an operator keyword, even when
    -- its expanded text equals an operator name such as STREQUAL.
    if not tok_quoted and (up == "MATCHES" or up == "STREQUAL" or up == "EQUAL" or up == "LESS" or up == "GREATER" or up == "STRGREATER" or up == "STRLESS" or up == "STRGREATER_EQUAL" or up == "STRLESS_EQUAL" or up == "VERSION_LESS" or up == "VERSION_GREATER" or up == "VERSION_EQUAL" or up == "LESS_EQUAL" or up == "GREATER_EQUAL" or up == "VERSION_LESS_EQUAL" or up == "VERSION_GREATER_EQUAL" or up == "IN_LIST") then
      if peek() ~= nil then nextarg() end
      return false
    end
    if up == "NOT" and not tok_quoted then
      local _ntok = nextarg()
      local _nup = tostring(_ntok or ""):upper()
      -- NOT TARGET is the unary form only when the token after TARGET
      -- is not a binary operator such as IN_LIST. An operand spelled
      -- TARGET with a following binary operator parses as a value.
      if _nup == "TARGET" and not _IF_GUARD[tostring(peek() or ""):upper()] then
        local _nname = tostring(nextarg() or "")
        return not target_visible_from(_nname, (cur_dir() and cur_dir().src) or "")
      elseif _nup == "DEFINED" then return not is_defined(nextarg())
      elseif _nup == "COMMAND" then local _cn3 = nextarg(); return not (commands[tostring(_cn3):lower()] ~= nil or functions[tostring(_cn3):lower()] ~= nil)
      elseif _nup == "EXISTS" then local _p3 = nextarg(); local _f3 = io.open(tostring(_p3), "r"); if _f3 then _f3:close() end; return _f3 == nil
      elseif _nup == "POLICY" then local _pn3 = nextarg(); return not (_pn3 ~= nil and tostring(_pn3):match("^CMP%d%d%d%d$") ~= nil)
      else
        -- rewind one token: put the operand back by stepping pos back
        pos = pos - 1
        return not parse_primary()
      end
    elseif up == "DEFINED" and not tok_quoted then local n = nextarg(); return is_defined(n)
    elseif up == "COMMAND" and not tok_quoted then local n = nextarg(); return commands[tostring(n):lower()] ~= nil or functions[tostring(n):lower()] ~= nil
    elseif up == "TARGET" and not tok_quoted
      and (peek() == nil or tostring(peek()):upper() == "AND" or tostring(peek()):upper() == "OR" or peek() == ")"
           or not _IF_GUARD[tostring(peek() or ""):upper()]) then
      local n = tostring(nextarg())
      return target_visible_from(n, (cur_dir() and cur_dir().src) or "")
    elseif up == "EXISTS" and not tok_quoted then local p = nextarg(); local f = io.open(tostring(p), "r"); if f then f:close(); return true end; return false
    elseif up == "IS_DIRECTORY" and not tok_quoted then local p = tostring(nextarg()); if repl.is_dir then return repl.is_dir(p) end; local h = io.popen("test -d '" .. p:gsub("'", "'\\''") .. "' && echo y"); local o = h:read("*a"); h:close(); return o:find("y") ~= nil
    elseif up == "IS_ABSOLUTE" and not tok_quoted then local p = tostring(nextarg()); local v2 = get_var(p) or p; return tostring(v2):sub(1,1) == "/"
    elseif up == "IS_SYMLINK" and not tok_quoted then local p = tostring(nextarg()); if repl.is_symlink then return repl.is_symlink(p) end; local h = io.popen("test -L '" .. p:gsub("'", "'\\''") .. "' && echo y"); local o = h:read("*a"); h:close(); return o ~= nil and o:find("y") ~= nil
    elseif up == "IS_READABLE" and not tok_quoted then local p = tostring(nextarg()); if repl.access then return repl.access(p, "r") end; local h = io.popen("test -r '" .. p:gsub("'", "'\\''") .. "' && echo y"); local o = h:read("*a"); h:close(); return o ~= nil and o:find("y") ~= nil
    elseif up == "IS_WRITABLE" and not tok_quoted then local p = tostring(nextarg()); if repl.access then return repl.access(p, "w") end; local h = io.popen("test -w '" .. p:gsub("'", "'\\''") .. "' && echo y"); local o = h:read("*a"); h:close(); return o ~= nil and o:find("y") ~= nil
    elseif up == "IS_EXECUTABLE" and not tok_quoted then local p = tostring(nextarg()); if repl.access then return repl.access(p, "x") end; local h = io.popen("test -x '" .. p:gsub("'", "'\\''") .. "' && echo y"); local o = h:read("*a"); h:close(); return o ~= nil and o:find("y") ~= nil
    elseif up == "POLICY" and not tok_quoted
      and (peek() == nil or tostring(peek()):upper() == "AND" or tostring(peek()):upper() == "OR" or peek() == ")"
           or not _IF_GUARD[tostring(peek() or ""):upper()]) then local n = nextarg(); return n ~= nil and tostring(n):match("^CMP%d%d%d%d$") ~= nil
    elseif up == "BOOL" and not tok_quoted then local v = nextarg(); return truthy(v)
    elseif up == "TEST" and not tok_quoted and (peek() == nil or tostring(peek()):upper() == "AND" or tostring(peek()):upper() == "OR" or peek() == ")" or not _IF_GUARD[tostring(peek()):upper()]) then local n = nextarg(); for _, _tt in ipairs(tests_list or {}) do if _tt.name == tostring(n) then return true end end; return false
    end
    -- binary ops handled by caller; here tok is a value: peek for binop
    local op = peek()
    if op then
      local uop = tostring(op):upper()
      local binops = _IF_BINOPS
      -- IN_LIST must reach its own branch below. The generic binop
      -- branch dereferences the RHS list variable name as a value
      -- and errors when the list variable is undefined in scope.
      if binops[uop] and uop ~= "IN_LIST" then
        nextarg()
        local rhs = nextarg()
        local rhs_is_group = false
        if rhs == "(" and not (qflags and qflags[pos - 1]) then
          local _gv = parse_expr()
          if peek() == ")" then nextarg() end
          rhs = _gv and "1" or "0"
          rhs_is_group = true
        end
        local rhs_idx = pos - 1
        local rhs_quoted = rhs_is_group or (qflags and qflags[rhs_idx] or false)
        if rhs == nil then
          local _cn2 = S._cur_node
          local _qa = {}
          for _i = 1, #args do _qa[#_qa+1] = '"' .. tostring(args[_i]) .. '"' end
          local _loc2 = _cn2 and (basename(tostring(_cn2.file)) .. ":" .. tostring(_cn2.line)) or "unknown:0"
          local _cmd2 = _cn2 and tostring(_cn2.orig or "if"):lower() or "if"
          error("CMake Error at " .. _loc2 .. " (" .. _cmd2 .. "):\n  " .. (_cmd2 == "elseif" and "" or (_cmd2 .. " ")) .. "given arguments:\n\n    " .. table.concat(_qa, " ") .. "\n\n  Unknown arguments specified", 0)
        end
        local _ltok = tok_quoted and tostring(tok) or _deref(tok)
        local _rtok = rhs_quoted and tostring(rhs) or _deref(rhs)
        if uop == "STREQUAL" then
          -- Harvest only when one side is a bare variable name and the other
          -- side is a literal token (not a variable). qflags not available
          -- per-operand here beyond tok_quoted for LHS; RHS literal check:
          -- a second get_var lookup distinguishes bare names from literals
          -- only weakly, so require the variable side to be a known knob
          -- candidate (has cache_meta entry or is CMAKE_BUILD_TYPE-like).
          local _ln = tostring(tok); local _rn = tostring(rhs)
          local _lvar = (_ln ~= _ltok) or (cache_meta[_ln] ~= nil)
          local _rvar = (_rn ~= _rtok) or (cache_meta[_rn] ~= nil)
          if _lvar and not _rvar then knob_note_compare(_ln, _rtok)
          elseif _rvar and not _lvar then knob_note_compare(_rn, _ltok) end
        end
        if uop == "EQUAL" then local _na, _nb = tonumber(_ltok), tonumber(_rtok); return _na ~= nil and _nb ~= nil and _na == _nb
        elseif uop == "LESS" then local _na, _nb = tonumber(_ltok), tonumber(_rtok); if _na == nil or _nb == nil then return false end; return _na < _nb
        elseif uop == "GREATER" then local _na, _nb = tonumber(_ltok), tonumber(_rtok); if _na == nil or _nb == nil then return false end; return _na > _nb
        elseif uop == "STREQUAL" then return _ltok == _rtok
        elseif uop == "MATCHES" then
          return ere_find(_ltok, tostring(rhs))
        elseif uop == "IN" then -- tok IN list : args are list elements after? cmake: <value> IN <list> ; list is single var-expanded string
          return false
        elseif uop == "VERSION_LESS" then return version_cmp(_ltok, _rtok) < 0
        elseif uop == "VERSION_GREATER" then return version_cmp(_ltok, _rtok) > 0
        elseif uop == "STRGREATER" then return _ltok > _rtok
        elseif uop == "STRLESS" then return _ltok < _rtok
        elseif uop == "STRGREATER_EQUAL" then return _ltok >= _rtok
        elseif uop == "STRLESS_EQUAL" then return _ltok <= _rtok
        elseif uop == "VERSION_GREATER_EQUAL" then return version_cmp(_ltok, _rtok) >= 0
        elseif uop == "VERSION_LESS_EQUAL" then return version_cmp(_ltok, _rtok) <= 0
        elseif uop == "VERSION_EQUAL" then return version_cmp(_ltok, _rtok) == 0
        elseif uop == "LESS_EQUAL" then
          if tostring(_ltok):find(".", 1, true) or tostring(_rtok):find(".", 1, true) then return version_cmp(_ltok, _rtok) <= 0 end
          return (tonumber(_ltok) or 0) <= (tonumber(_rtok) or 0)
        elseif uop == "GREATER_EQUAL" then
          if tostring(_ltok):find(".", 1, true) or tostring(_rtok):find(".", 1, true) then return version_cmp(_ltok, _rtok) >= 0 end
          return (tonumber(_ltok) or 0) >= (tonumber(_rtok) or 0)
        elseif uop == "IS_NEWER_THAN" then return false
        end
      end
      if uop == "IN_LIST" then
        nextarg(); local lst = nextarg()
        local _needle = _deref(tok)
        -- lst may be a bare variable name (unquoted) or the expanded list string; resolve bare var name first
        local _lstval = lst
        local _lv = nil
        do
          local _rv0, _ri0, _rp0 = _resolve_name(tostring(lst))
          if _rp0 and type(_rv0) == "userdata" and repl.th_contains then
            return repl.th_contains(_rv0, tostring(_needle))
          end
          if not _rp0 then
            local _cv8 = cache_vars[tostring(lst)]
            if type(_cv8) == "userdata" and repl.th_contains then
              return repl.th_contains(_cv8, tostring(_needle))
            end
          end
        end
        if lst ~= nil and not tostring(lst):find(";", 1, true) then _lv = get_var(tostring(lst)); if _lv ~= nil then _lstval = _lv end end
        do
          local _rv, _ri2, _rp2 = _resolve_name(tostring(lst))
          if _rp2 and S._is_rope(_rv) then
            local _rc = S._rope_contains(_rv, tostring(_needle))
            if _rc ~= nil then return _rc end
          end
          if _rp2 and type(_rv) == "userdata" and repl.th_contains then
            return repl.th_contains(_rv, tostring(_needle))
          end
          if not _rp2 then
            local _cv9 = cache_vars[tostring(lst)]
            if type(_cv9) == "userdata" and repl.th_contains then
              return repl.th_contains(_cv9, tostring(_needle))
            end
          end
        end
        local _elems = list_of(_lstval)
        -- Knob inference only for a bare defined needle variable and
        -- short lists. Literal needles skip all meta writes.
        if _lv ~= nil and tok ~= nil and tostring(tok) ~= "" and #_elems < 64
          and not tostring(tok):find("[/\\; ]", 1, false) and get_var(tostring(tok)) ~= nil then
          for _, _el in ipairs(_elems) do knob_note_compare(tostring(tok), tostring(_el)) end
        end
        for _, x in ipairs(_elems) do if tostring(x) == tostring(_needle) then return true end end
        return false
      end
    end
    -- single token truthiness: expand variable name if tok is a defined var name?
    -- cmake: if(FOO) dereferences FOO. Our args were already ${}-expanded at command level,
    -- but bare names remain. Dereference one level if get_var(tok) exists and tok is not a constant.
    local _ts = tostring(tok)
    local _const_up = _ts:upper()
    if _const_up == "TRUE" or _const_up == "ON" or _const_up == "YES" or _const_up == "1" then return true end
    if _const_up == "FALSE" or _const_up == "OFF" or _const_up == "NO" or _const_up == "0" or _const_up == "N" or _const_up == "IGNORE" or _const_up == "NOTFOUND" then return false end
    if _ts:find("/", 1, true) or _ts:find(";", 1, true) or _ts:find(" ", 1, true) then return truthy(_ts) end
    if tonumber(_ts) ~= nil then return truthy(_ts) end
    local v = get_var(_ts)
    if v ~= nil then v = tostring(v)
      -- if tok itself is a true/false constant word, prefer literal
      local u = tostring(tok):upper()
      if u == "TRUE" or u == "ON" or u == "YES" or u == "1" or u == "FALSE" or u == "OFF" or u == "0" then return truthy(tok) end
      return truthy(v)
    end
    -- Undefined variable: false for unquoted tokens (cmake if(<var>) dereferences
    -- any bare word, including hyphenated names such as RunCMake-prep-file).
    -- Quoted tokens and recognised constants evaluate as literals.
    local _u0 = tostring(tok):upper()
    if tok_quoted then return truthy(tostring(tok)) end
    if _u0 == "TRUE" or _u0 == "ON" or _u0 == "YES" or _u0 == "1" or tonumber(tok) ~= nil then return truthy(tok) end
    if _u0 == "FALSE" or _u0 == "OFF" or _u0 == "NO" or _u0 == "0" or _u0 == "N" or _u0 == "IGNORE" or _u0 == "NOTFOUND" then return false end
    return false
  end
  function parse_expr()
    -- AND/OR have equal precedence and evaluate left to right (CMake docs).
    local v = parse_primary()
    while peek() and (tostring(peek()):upper() == "AND" or tostring(peek()):upper() == "OR") do
      local op = tostring(nextarg()):upper()
      local rhs = parse_primary()
      if op == "AND" then v = v and rhs else v = v or rhs end
    end
    return v
  end
  local r = parse_expr()
  if pos <= #args then
    local _cn = S._cur_node
    local _quoted_args = {}
    for _i = 1, #args do _quoted_args[#_quoted_args+1] = '"' .. tostring(args[_i]) .. '"' end
    local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
    local _cmdname = _cn and tostring(_cn.orig or "if"):lower() or "if"
    error("CMake Error at " .. _loc .. " (" .. _cmdname .. "):\n  " .. (_cmdname == "elseif" and "" or (_cmdname .. " ")) .. "given arguments:\n\n    " .. table.concat(_quoted_args, " ") .. "\n\n  Unknown arguments specified", 0)
  end
  return r
end
function version_cmp(a, b)
  local function parts(s) local t = {}; for n in tostring(s):gmatch("[^%.]+") do t[#t+1] = tonumber(n) or 0 end; return t end
  local pa, pb = parts(a), parts(b)
  local n = math.max(#pa, #pb)
  for i = 1, n do local x = pa[i] or 0; local y = pb[i] or 0; if x ~= y then return x < y and -1 or 1 end end
  return 0
end

-- list()
reg("list", function(args)
  local sub = tostring(args[1] or ""):upper()
  if _ep2_on then S._list_calls = S._list_calls or {}; S._list_calls[sub] = (S._list_calls[sub] or 0) + 1 end
  local _t_l0 = _ep2_on and _now() or 0
  local var = args[2]
  local function list_error(msg)
    local _cn = S._cur_node
    local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
    io.stderr:write("CMake Error at " .. _loc .. " (list):\n  " .. msg .. "\n\n")
    S.send_error = true
  end
  local function list_range_error(idx, n)
    -- upstream: list index: IDX out of range (-(n), n-1); empty: (0, 0) with var
    if n == 0 then list_error("list index: " .. tostring(var) .. ", " .. tostring(idx) .. " out of range (0, 0)")
    else list_error("list index: " .. tostring(math.floor(idx)) .. " out of range (" .. tostring(-n) .. ", " .. tostring(n - 1) .. ")") end
  end
  local function _th_raw()
    local _rv, _ri, _rp = _resolve_name(var)
    if _rp and _rv ~= _UNDEF and _rv ~= nil then
      if _is_future(_rv) then _rv = _materialize_future(_rv) end
      return _rv, _ri, true
    end
    local _cv = cache_vars[var]
    if _is_future(_cv) then _cv = _materialize_future(_cv) end
    return _cv, nil, false
  end
  local function _th_own(_ri, _rp, _raw)
    if not _rp then return false end
    if _ri ~= #scopes then return false end
    local _sc = scopes[_ri]
    if not _sc then return false end
    if not _scope_has_own(_sc, var) then return false end
    local _h = rawget(_sc, "__cfake_hist")
    if _h then
      local _e = rawget(_h, var)
      if _e ~= nil and #_e.s > 1 then
        -- older snapshots may alias this userdata; clone unless
        -- every hist entry is this same userdata (rewrite chain)
        for _i2 = 1, #_e.s do if _e.v[_i2] ~= _raw then return false end end
      end
    end
    return true
  end
  local function _th_writable()
    local _raw, _ri, _rp = _th_raw()
    if not S._th_is(_raw) then return nil, _raw end
    local _w = S._th_owned_clone(_raw, _th_own(_ri, _rp, _raw))
    return _w, _raw
  end
  local function _th_elems_from_args(from)
    local _out = {}
    for i = from, #args do
      local _av = tostring(args[i])
      if _av == "\001EMPTY\001" then
      elseif _av == "" then _out[#_out+1] = ""
      else for _, _part in ipairs(list_of(_av)) do _out[#_out+1] = _part end end
    end
    return _out
  end

  if sub == "APPEND" then
    do local _w, _raw0 = _th_writable()
      if _w ~= nil then
        local _els = _th_elems_from_args(3)
        if #_els > 0 then repl.th_append_elems(_w, _els); set_var(var, _w) end
        if _ep2_on then _list_acc(sub, _t_l0) end
        return
      end
      if S._th_is(_raw0) then _raw0 = nil end
    end
    local _cur_s = get_var(var)
    local _simple = true
    if _cur_s ~= nil and (_cur_s:find("\\;", 1, true) or _cur_s:find("\001", 1, true)) then _simple = false end
    if _simple then
      for i = 3, #args do
        local _av = tostring(args[i])
        if _av ~= "\001EMPTY\001" and (_av:find("\\;", 1, true) or _av:find("\001", 1, true)) then _simple = false; break end
      end
    end
    if _simple then
      local _add = {}
      local _has_elem = false
      for i = 3, #args do
        local _av = tostring(args[i])
        if _av == "\001EMPTY\001" then
        elseif _av == "" then _add[#_add+1] = ""; _has_elem = true
        else _add[#_add+1] = _av; _has_elem = true end
      end
      if _has_elem then
        local _joined = table.concat(_add, ";")
        if _cur_s == nil or _cur_s == "" then set_var(var, _joined)
        else
          local _raw2, _ri2, _rp2 = _resolve_name(var)
          local _base2 = nil
          if _rp2 and _raw2 ~= _UNDEF and _raw2 ~= nil then _base2 = _raw2
          else _base2 = cache_vars[var] end
          if _is_future(_base2) then _base2 = _materialize_future(_base2) end
          if S._is_rope(_base2) or type(_base2) == "string" then
            local _nd2 = S._rope_append_node(_base2, {";", _joined}); rawset(_nd2, "_simple", true)
            if (rawget(_nd2, "_elem_count") or 0) >= 64 and repl.th_new then
              local _ud = S._th_maybe(S._rope_flat(_nd2)); if type(_ud) ~= "userdata" then _ud = nil end
              if _ud ~= nil then S._th_fresh[_ud] = true; set_var(var, _ud)
              else set_var(var, _nd2) end
            else set_var(var, _nd2) end
          else
            set_var(var, _cur_s .. ";" .. _joined)
          end
        end
      end
    elseif _cur_s == nil or _cur_s == "" then
      local _parts = {}
      for i = 3, #args do
        local _av = tostring(args[i])
        if _av == "\001EMPTY\001" then
        elseif _av == "" then
          _parts[#_parts+1] = ""
        else
          for _, _part in ipairs(list_of(_av)) do _parts[#_parts+1] = _part end
        end
      end
      set_var(var, join_list(_parts))
    else
      local cur = list_of(_cur_s)
      for i = 3, #args do
        local _av = tostring(args[i])
        if _av == "\001EMPTY\001" then
        elseif _av == "" then
          cur[#cur+1] = ""
        else
          for _, _part in ipairs(list_of(_av)) do cur[#cur+1] = _part end
        end
      end
      set_var(var, join_list(cur))
    end
  elseif sub == "PREPEND" then
    do local _w = _th_writable()
      if _w ~= nil then
        local _els = _th_elems_from_args(3)
        if #_els > 0 then repl.th_insert_elems(_w, 0, _els); set_var(var, _w) end
        if _ep2_on then _list_acc(sub, _t_l0) end
        return
      end
    end
    local cur = list_of(get_var(var)); local pre = {}
    for i = 3, #args do
      for _, _part in ipairs(list_of(tostring(args[i]))) do pre[#pre+1] = _part end
    end
    for _, x in ipairs(cur) do pre[#pre+1] = x end
    set_var(var, join_list(pre))
  elseif sub == "GET" then
    local idx = tonumber(args[3]); local outvar = args[4]
    do local _rawg = _th_raw()
      if S._th_is(_rawg) then
        local _n = repl.th_len(_rawg)
        if idx == nil then list_range_error(0, _n); set_var(outvar, ""); if _ep2_on then _list_acc(sub, _t_l0) end; return end
        local _ii = idx; if _ii < 0 then _ii = _n + _ii end
        if _ii < 0 or _ii >= _n then list_range_error(idx, _n); set_var(outvar, ""); if _ep2_on then _list_acc(sub, _t_l0) end; return end
        set_var(outvar, repl.th_get(_rawg, _ii))
        if _ep2_on then _list_acc(sub, _t_l0) end
        return
      end
    end
    if repl.list_get and idx ~= nil then
      local _gv = repl.list_get(tostring(get_var(var) or ""), idx)
      if _gv ~= nil then set_var(outvar, _gv); if _ep2_on then _list_acc(sub, _t_l0) end; return end
      local _lst0 = list_of(get_var(var)); local _orig0 = idx
      if _orig0 < 0 then _orig0 = #_lst0 + _orig0 end
      list_range_error(idx, #_lst0); set_var(outvar, ""); if _ep2_on then _list_acc(sub, _t_l0) end; return
    end
    local lst = list_of(get_var(var))
    if idx == nil then list_range_error(0, #lst); set_var(outvar, ""); return end
    local _orig = idx
    if idx < 0 then idx = #lst + idx end
    if idx < 0 or idx >= #lst then list_range_error(_orig, #lst); set_var(outvar, ""); return end
    set_var(outvar, lst[idx+1] or "")
  elseif sub == "LENGTH" then
    do local _rawl = _th_raw()
      if S._th_is(_rawl) then set_var(args[3], tostring(repl.th_len(_rawl))); if _ep2_on then _list_acc(sub, _t_l0) end; return end
    end
    if repl.list_len then set_var(args[3], tostring(repl.list_len(tostring(get_var(var) or ""))))
    else set_var(args[3], tostring(#list_of(get_var(var)))) end
  elseif sub == "FIND" then
    do local _rawf = _th_raw()
      if S._th_is(_rawf) then set_var(args[4], tostring(repl.th_find(_rawf, tostring(args[3] or "")))); if _ep2_on then _list_acc(sub, _t_l0) end; return end
    end
    local lst = list_of(get_var(var)); local needle = args[3]; local found = -1
    for i, x in ipairs(lst) do if x == needle then found = i - 1; break end end
    set_var(args[4], tostring(found))
  elseif sub == "JOIN" then
    -- list(JOIN <list> <glue> <outvar>)
    local lst = list_of(get_var(var))
    local glue = tostring(args[3] or "")
    local _out = {}; for _, _x in ipairs(lst) do _out[#_out+1] = tostring(_x) end
    set_var(args[4], table.concat(_out, glue))
  elseif sub == "REMOVE_AT" then
    do local _w = _th_writable()
      if _w ~= nil then
        local _n = repl.th_len(_w)
        local _idxs = {}
        for i = 3, #args do
          local _idx = tonumber(args[i])
          if _idx == nil then list_range_error(0, _n) else _idxs[#_idxs+1] = _idx end
        end
        table.sort(_idxs, function(a,b) return a > b end)
        for _, _idx in ipairs(_idxs) do
          local _ii = _idx; if _ii < 0 then _ii = _n + _ii end
          if _ii < 0 or _ii >= _n then list_range_error(_idx, _n)
          else repl.th_delete_at(_w, _ii); _n = _n - 1 end
        end
        set_var(var, _w)
        if _ep2_on then _list_acc(sub, _t_l0) end
        return
      end
    end
    local lst = list_of(get_var(var))
    for i = #args, 3, -1 do
      local idx = tonumber(args[i])
      if idx == nil then list_range_error(0, #lst) end
      local orig = idx
      if idx < 0 then idx = #lst + idx end
      if idx < 0 or idx >= #lst then list_range_error(orig, #lst) else table.remove(lst, idx + 1) end
    end
    set_var(var, join_list(lst))
  elseif sub == "REMOVE_ITEM" then
    do local _w = _th_writable()
      if _w ~= nil then
        for i = 3, #args do repl.th_remove_item(_w, tostring(args[i] or "")) end
        set_var(var, _w)
        if _ep2_on then _list_acc(sub, _t_l0) end
        return
      end
    end
    local _raw3, _ri3, _rp3 = _resolve_name(var)
    local _base3 = nil
    if _rp3 and _raw3 ~= _UNDEF and _raw3 ~= nil then _base3 = _raw3 else _base3 = cache_vars[var] end
    if S._is_rope(_base3) and rawget(_base3, "_simple") == true then
      local _rem3 = {}
      for i = 3, #args do _rem3[tostring(args[i])] = true end
      local _keep3 = {}
      local _set3 = S._rope_ensure_set(_base3)
      local _parts3 = _base3.parts
      local _np3 = {}
      for _pi3 = 1, #_parts3 do
        local _pv3 = tostring(_parts3[_pi3])
        if _pv3 == ";" then
          -- separator chunk: materialize only if a kept element precedes
        elseif _set3 ~= nil and _set3[_pv3] ~= nil and not _rem3[_pv3] and _pv3 ~= "" then
          _np3[#_np3+1] = (#_np3 > 0 and ";" or "") .. _pv3; _keep3[_pv3] = true
        elseif _pv3 ~= "" and not _pv3:find(";", 1, true) then
          if not _rem3[_pv3] then _np3[#_np3+1] = (#_np3 > 0 and ";" or "") .. _pv3; _keep3[_pv3] = true end
        else
          local _els3 = list_of(_pv3)
          for _, _el3 in ipairs(_els3) do
            if not _rem3[_el3] then _np3[#_np3+1] = (#_np3 > 0 and ";" or "") .. _el3; _keep3[_el3] = true end
          end
        end
      end
      if #_np3 == 0 then set_var(var, "")
      else
        local _node3 = {__rope = true, parts = _np3, _simple = true, _flat = table.concat(_np3, "")}
        local _ec3 = 0
        -- _elem_count must count kept elements including duplicates;
        -- recount from _np3 chunks (each chunk holds one element here).
        _ec3 = #_np3
        rawset(_node3, "_elem_count", _ec3); rawset(_node3, "_set_len", _ec3)
        local _ns3 = {}; local _idx3b = 0
        for _, _ch3 in ipairs(_np3) do local _el3b = _ch3:sub(1, 1) == ";" and _ch3:sub(2) or _ch3; _idx3b = _idx3b + 1; if _ns3[_el3b] == nil then _ns3[_el3b] = _idx3b end end
        rawset(_node3, "_elem_set", _ns3)
        set_var(var, _node3)
      end
    else
      local lst = list_of(get_var(var)); local rem = {}
      for i = 3, #args do rem[tostring(args[i])] = true end
      local out = {}; for _, x in ipairs(lst) do if not rem[x] then out[#out+1] = x end end
      set_var(var, join_list(out))
    end
  elseif sub == "INSERT" then
    do local _w = _th_writable()
      if _w ~= nil then
        local _n = repl.th_len(_w)
        local _pos = tonumber(args[3])
        if _pos == nil then _pos = _n end
        if _pos < 0 then _pos = _n + _pos end
        if _pos < 0 then _pos = 0 end
        if _pos > _n then _pos = _n end
        local _els = _th_elems_from_args(4)
        if #_els > 0 then repl.th_insert_elems(_w, _pos, _els); set_var(var, _w) end
        if _ep2_on then _list_acc(sub, _t_l0) end
        return
      end
    end
    local lst = list_of(get_var(var)); local idx = tonumber(args[3]) or (#lst)
    for i = 4, #args do
      for _, _part in ipairs(list_of(tostring(args[i]))) do table.insert(lst, idx + 1, _part); idx = idx + 1 end
    end
    set_var(var, join_list(lst))
  elseif sub == "SORT" then
    local lst = list_of(get_var(var))
    local insensitive = false; local descending = false; local natural = false
    local i = 3
    while i <= #args do
      if args[i] == "CASE" then
        if tostring(args[i+1] or "") == "INSENSITIVE" then insensitive = true end; i = i + 2
      elseif args[i] == "ORDER" then
        if tostring(args[i+1] or "") == "DESCENDING" then descending = true end; i = i + 2
      elseif args[i] == "COMPARE" then
        if tostring(args[i+1] or "") == "NATURAL" then natural = "natural" end
        if tostring(args[i+1] or "") == "FILE_BASENAME" then natural = "basename" end; i = i + 2
      else i = i + 1 end
    end
    local function _natcmp(a, b)
      local ia, ib = 1, 1
      while ia <= #a and ib <= #b do
        local ca, cb = a:sub(ia, ia), b:sub(ib, ib)
        if ca:match("%d") and cb:match("%d") then
          local na = a:match("^%d+", ia); local nb = b:match("^%d+", ib)
          local va, vb = tonumber(na) or 0, tonumber(nb) or 0
          if va ~= vb then return va < vb end
          if #na ~= #nb then return #na < #nb end
          ia = ia + #na; ib = ib + #nb
        else
          local xa = insensitive and ca:lower() or ca
          local xb = insensitive and cb:lower() or cb
          if xa ~= xb then return xa < xb end
          ia = ia + 1; ib = ib + 1
        end
      end
      return #a < #b
    end
    table.sort(lst, function(a, b)
      local sa, sb = tostring(a), tostring(b)
      if natural == "basename" then sa = basename(sa); sb = basename(sb) end
      local cmp
      if natural == "natural" or natural == true then
        local ka, kb = sa, sb
        if insensitive then ka, kb = ka:lower(), kb:lower() end
        if _natcmp(ka, kb) then cmp = -1 elseif _natcmp(kb, ka) then cmp = 1 else cmp = 0 end
      else
        local ka, kb = sa, sb
        if insensitive then ka, kb = ka:lower(), kb:lower() end
        if ka < kb then cmp = -1 elseif ka > kb then cmp = 1 else cmp = 0 end
      end
      if descending then cmp = -cmp end
      return cmp < 0
    end)
    set_var(var, join_list(lst))
  elseif sub == "REVERSE" then
    local lst = list_of(get_var(var)); local out = {}
    for i = #lst, 1, -1 do out[#out+1] = lst[i] end; set_var(var, join_list(out))
  elseif sub == "SUBLIST" then
    local lst = list_of(get_var(var)); local start = tonumber(args[3]) or 0; local len = tonumber(args[4]) or 0
    if len < 0 then len = #lst - start end
    local out = {}; for i = start + 1, math.min(#lst, start + len) do out[#out+1] = lst[i] end
    set_var(args[5], join_list(out))
  elseif sub == "TRANSFORM" then
    local lst = list_of(get_var(var)); local op = tostring(args[3] or ""):upper()
    local outvar = nil; local selector = nil; local selargs = {}
    local op_args = {}; local i = 4
    while i <= #args do
      local a = args[i]
      if a == "OUTPUT_VARIABLE" then outvar = args[i+1]; i = i + 2
      elseif a == "AT" or a == "FOR" or a == "REGEX" then
        selector = a
        i = i + 1
        while i <= #args and args[i] ~= "OUTPUT_VARIABLE" and args[i] ~= "AT" and args[i] ~= "FOR" and args[i] ~= "REGEX" do
          selargs[#selargs+1] = args[i]; i = i + 1
        end
      elseif a == "STRIP" then
        -- GENEX_STRIP action handled below as op
        op_args[#op_args+1] = a; i = i + 1
      else op_args[#op_args+1] = a; i = i + 1 end
    end
    local function _selected(idx)
      if selector == nil then return true end
      if selector == "AT" then
        for _, sa in ipairs(selargs) do
          local n = tonumber(sa)
          if n then
            local ii = n
            if ii < 0 then ii = #lst + ii end
            if idx == ii then return true end
          end
        end
        return false
      elseif selector == "FOR" then
        local start = tonumber(selargs[1]) or 0
        local stop = tonumber(selargs[2]) or 0
        local step = tonumber(selargs[3]) or 1
        if stop < 0 then stop = #lst + stop end
        if start < 0 then start = #lst + start end
        local ix = start
        local guard = 0
        while guard < 10000 do
          guard = guard + 1
          if step > 0 and ix > stop then break end
          if step < 0 and ix < stop then break end
          if ix == idx then return true end
          ix = ix + step
          if step == 0 then break end
        end
        return false
      elseif selector == "REGEX" then
        return ere_find(tostring(lst[idx+1] or ""), tostring(selargs[1] or ""))
      end
      return true
    end
    local out = {}
    for idx, x in ipairs(lst) do
      local v = tostring(x)
      if _selected(idx - 1) then
        if op == "PREPEND" then v = tostring(op_args[1] or "") .. v
        elseif op == "APPEND" then v = v .. tostring(op_args[1] or "")
        elseif op == "TOLOWER" then v = v:lower()
        elseif op == "TOUPPER" then v = v:upper()
        elseif op == "STRIP" then v = v:gsub("^%s+", ""):gsub("%s+$", "")
        elseif op == "REPLACE" then v = ere_replace_all(v, tostring(op_args[1] or ""), tostring(op_args[2] or ""))
        elseif op == "GENEX_STRIP" then
          local _known_nocolon = {CONFIG=true, PLATFORM_ID=true, COMPILE_LANGUAGE=true, HOST_SYSTEM_NAME=true, HOST_SYSTEM_PROCESSOR=true, SYSTEM_NAME=true}
          local _out3 = {}; local _i3 = 1
          while _i3 <= #v do
            if v:sub(_i3, _i3 + 1) == "$<" then
              local _d = 1; local _start3 = _i3; _i3 = _i3 + 2
              local _inner3 = {}
              while _i3 <= #v and _d > 0 do
                if v:sub(_i3, _i3 + 1) == "$<" then _d = _d + 1; _inner3[#_inner3+1] = "$<"; _i3 = _i3 + 2
                elseif v:sub(_i3, _i3) == ">" then _d = _d - 1; if _d > 0 then _inner3[#_inner3+1] = ">" end; _i3 = _i3 + 1
                else _inner3[#_inner3+1] = v:sub(_i3, _i3); _i3 = _i3 + 1 end
              end
              -- strip every balanced $<...> (GENEX_STRIP semantics)
              local _inn3 = table.concat(_inner3)
            else _out3[#_out3+1] = v:sub(_i3, _i3); _i3 = _i3 + 1 end
          end
          v = table.concat(_out3)
        end
      end
      out[#out+1] = v
    end
    if outvar then set_var(outvar, join_list(out)) else set_var(var, join_list(out)) end
  elseif sub == "REMOVE_DUPLICATES" then
    do local _w = _th_writable()
      if _w ~= nil then repl.th_dedup(_w); set_var(var, _w); if _ep2_on then _list_acc(sub, _t_l0) end; return end
    end
    local lst = list_of(get_var(var))
    local seen = {}; local out = {}
    for _, x in ipairs(lst) do if not seen[tostring(x)] then seen[tostring(x)] = true; out[#out+1] = x end end
    set_var(var, join_list(out))
  elseif sub == "FILTER" then
    -- list(FILTER <list> <INCLUDE|EXCLUDE> REGEX <regex>)
    local include = tostring(args[3] or ""):upper() == "INCLUDE"
    local pat = tostring(args[5] or "")
    if repl.list_filter then
      set_var(var, repl.list_filter(tostring(get_var(var) or ""), pat, include))
    else
      local lst = list_of(get_var(var))
      local out = {}
      for _, x in ipairs(lst) do
        local m = ere_find(tostring(x), pat)
        if include == m then out[#out+1] = x end
      end
      set_var(var, join_list(out))
    end
  elseif sub == "POP_FRONT" or sub == "POP_BACK" then
    local lst = list_of(get_var(var))
    local n_out = #args - 2
    local npop = n_out > 0 and n_out or 1
    local popped = {}
    if sub == "POP_FRONT" then
      for _i = 1, npop do popped[_i] = lst[1]; table.remove(lst, 1) end
    else
      for _i = 1, npop do popped[_i] = lst[#lst]; lst[#lst] = nil end
    end
    for _i = 3, #args do
      if popped[_i - 2] ~= nil then set_var(args[_i], popped[_i - 2])
      else _scope_set(cur_scope(), tostring(args[_i]), _UNDEF) end
    end
    if #lst == 0 then _scope_set(cur_scope(), tostring(var), _UNDEF)
    else set_var(var, join_list(lst)) end
  end
  if _ep2_on then _list_acc(sub, _t_l0) end
end)

-- minimal JSON parser for string(JSON ...)
local JSON_NULL = {__json_null = true}
local function json_parse(s)
  local pos = 1
  local n = #s
  local parse_value
  local function skip_ws()
    while pos <= n and s:sub(pos, pos):match("%s") do pos = pos + 1 end
  end
  local function parse_string()
    pos = pos + 1
    local out = {}
    while pos <= n do
      local c = s:sub(pos, pos)
      if c == '"' then pos = pos + 1; return table.concat(out) end
      if c == "\\" then
        local e = s:sub(pos + 1, pos + 1)
        if e == "n" then out[#out+1] = "\n"
        elseif e == "t" then out[#out+1] = "\t"
        elseif e == "r" then out[#out+1] = "\r"
        elseif e == "b" then out[#out+1] = "\b"
        elseif e == "f" then out[#out+1] = "\f"
        elseif e == "/" then out[#out+1] = "/"
        elseif e == "\\" then out[#out+1] = "\\"
        elseif e == '"' then out[#out+1] = '"'
        elseif e == "u" then
          local hex = s:sub(pos + 2, pos + 5)
          local code = tonumber(hex, 16) or 0
          pos = pos + 4
          if code < 128 then out[#out+1] = string.char(code)
          elseif code < 2048 then out[#out+1] = string.char(192 + math.floor(code / 64), 128 + (code % 64))
          else out[#out+1] = string.char(224 + math.floor(code / 4096), 128 + (math.floor(code / 64) % 64), 128 + (code % 64)) end
        else out[#out+1] = e end
        pos = pos + 2
      else
        out[#out+1] = c; pos = pos + 1
      end
    end
    return nil
  end
  parse_value = function()
    skip_ws()
    local c = s:sub(pos, pos)
    if c == "{" then
      pos = pos + 1
      local obj = {__json_obj = true}
      skip_ws()
      if s:sub(pos, pos) == "}" then pos = pos + 1; return obj end
      while true do
        skip_ws()
        local key = parse_string()
        if key == nil then return nil end
        skip_ws()
        if s:sub(pos, pos) ~= ":" then return nil end
        pos = pos + 1
        local val = parse_value()
        if val == nil then return nil end
        obj[key] = val
        skip_ws()
        local ch = s:sub(pos, pos)
        if ch == "}" then pos = pos + 1; return obj end
        if ch ~= "," then return nil end
        pos = pos + 1
      end
    elseif c == "[" then
      pos = pos + 1
      local arr = {__json_arr = true}
      skip_ws()
      if s:sub(pos, pos) == "]" then pos = pos + 1; return arr end
      while true do
        local val = parse_value()
        arr[#arr+1] = val
        skip_ws()
        local ch = s:sub(pos, pos)
        if ch == "]" then pos = pos + 1; return arr end
        if ch ~= "," then return nil end
        pos = pos + 1
      end
    elseif c == '"' then
      return parse_string()
    elseif s:sub(pos, pos + 3) == "true" then
      pos = pos + 4; return true
    elseif s:sub(pos, pos + 4) == "false" then
      pos = pos + 5; return false
    elseif s:sub(pos, pos + 3) == "null" then
      pos = pos + 4; return JSON_NULL
    else
      local num = s:match("^-?%d+%.?%d*[eE]?[%+%-]?%d*", pos)
      if not num or num == "" then return nil end
      pos = pos + #num
      return tonumber(num)
    end
  end
  local v = parse_value()
  skip_ws()
  if pos <= n then return nil end
  return v
end
local function json_equal(a, b)
  if a == JSON_NULL or b == JSON_NULL then return a == b end
  if type(a) ~= type(b) then return false end
  if type(a) == "table" then
    if (a.__json_obj or false) ~= (b.__json_obj or false) then return false end
    if a.__json_obj then
      for k, v in pairs(a) do
        if k ~= "__json_obj" and b[k] == nil and v ~= nil then return false end
        if k ~= "__json_obj" and not json_equal(v, b[k]) then return false end
      end
      for k, v in pairs(b) do
        if k ~= "__json_obj" and a[k] == nil and v ~= nil then return false end
      end
      return true
    else
      if #a ~= #b then return false end
      for i = 1, #a do if not json_equal(a[i], b[i]) then return false end end
      return true
    end
  end
  return a == b
end
-- string()
reg("string", function(args)
  local sub = tostring(args[1] or ""):upper()
  if sub ~= "LENGTH" and sub ~= "SUBSTRING" and sub ~= "FIND" then
    for _si = 2, #args do if S._is_rope(args[_si]) then args[_si] = S._rope_flat(args[_si]) end end
  else
    for _si = 3, #args do if S._is_rope(args[_si]) then args[_si] = S._rope_flat(args[_si]) end end
    -- LENGTH/SUBSTRING/FIND read args[2] (the input value). Ropes are
    -- flattened above starting at 3 to protect the outvar slot, which
    -- leaves args[2] as a rope/table: flatten it explicitly here.
    -- TH userdata: flatten via th_flat for these three subcommands.
    if S._is_rope(args[2]) then args[2] = S._rope_flat(args[2]) end
    if S._th_is(args[2]) and repl.th_flat then args[2] = repl.th_flat(args[2]) end
  end
  local _str_t0 = _ep2_on and _now() or 0
  local _str_key = "STR_" .. sub
  if sub == "CONCAT" then
    local parts = {}; for i = 3, #args do parts[#parts+1] = tostring(args[i]) end
    set_var(args[2], table.concat(parts, ""))
  elseif sub == "REPLACE" then
    local outvar, from, to = args[4], args[2], args[3]
    local parts = {}; for i = 5, #args do parts[#parts+1] = tostring(args[i]) end
    local s = table.concat(parts, "")
    -- cmake REPLACE is literal, not pattern: escape lua magic
    if tostring(from) ~= "" then
      local pat = tostring(from):gsub("([%%%(%).%+%-%*%?%[%]%^%$])", "%%%1")
      s = s:gsub(pat, function() return tostring(to) end)
    end
    set_var(outvar, s)
  elseif sub == "REGEX" then
    local op = tostring(args[2] or ""):upper()
    if op == "REPLACE" then
      local outvar, pat, repl = args[5], args[3], args[4]
      local parts = {}; for i = 6, #args do parts[#parts+1] = tostring(args[i]) end
      local s = table.concat(parts, "")
      local res = ere_replace_all(s, tostring(pat), tostring(repl))
      if res ~= nil then set_var(outvar, res) else set_var(outvar, s) end
    elseif op == "MATCH" then
      local outvar, pat = args[4], args[3]
      local parts = {}; for i = 5, #args do parts[#parts+1] = tostring(args[i]) end
      local s = table.concat(parts, "")
      ere_find(s, tostring(pat))
      set_var(outvar, get_var("CMAKE_MATCH_0") or "")
    elseif op == "MATCHALL" then
      local outvar, pat = args[4], args[3]
      local parts = {}; for i = 5, #args do parts[#parts+1] = tostring(args[i]) end
      local s = table.concat(parts, "")
      local out = {}
      -- Expand grouped alternation with ere_expand_alts, then scan left to
      -- right. At each position the earliest match wins; ties keep the
      -- longest. The old per-alternative collect sorted hits by start only
      -- and kept short hits for patterns like (.|x)y. Leftmost-longest
      -- scan matches ERE MATCHALL order and overlap rules.
      do
        local pos = 1
        local _pats = tostring(pat)
        while pos <= #s + 1 do
          local best_a, best_b = nil, nil
          if repl.ere_find then
            local _m, _a, _b = repl.ere_find(s, _pats, pos)
            if _m then best_a, best_b = _a, _b end
          else
            local _lp = ere_to_lua(_pats)
            local ok, a, b = pcall(function() return s:find(_lp, pos) end)
            if ok and a then best_a, best_b = a, b end
          end
          if not best_a then break end
          out[#out+1] = s:sub(best_a, best_b)
          if best_b < best_a then pos = best_a + 1 else pos = best_b + 1 end
          if best_a > #s then break end
        end
      end
      set_var(outvar, join_list(out))
    end
  elseif sub == "TOLOWER" then
    set_var(args[3], tostring(args[2] or ""):lower())
  elseif sub == "TOUPPER" then
    set_var(args[3], tostring(args[2] or ""):upper())
  elseif sub == "LENGTH" then
    if S._th_is(args[2]) and repl.th_flat then
      set_var(args[3], tostring(#repl.th_flat(args[2])))
    elseif S._is_rope(args[2]) then
      local _rl = rawget(args[2], "_len")
      if _rl == nil then _rl = 0; for _, _pp in ipairs(args[2].parts) do _rl = _rl + #_pp end; rawset(args[2], "_len", _rl) end
      set_var(args[3], tostring(_rl))
    else set_var(args[3], tostring(#tostring(args[2] or ""))) end
  elseif sub == "SUBSTRING" then
    local outvar, inp, start, len = args[5], args[2], tonumber(args[3]) or 0, tonumber(args[4]) or 0
    if S._is_rope(inp) then
      local _rl2 = rawget(inp, "_len")
      if _rl2 == nil then _rl2 = 0; for _, _pp in ipairs(inp.parts) do _rl2 = _rl2 + #_pp end; rawset(inp, "_len", _rl2) end
      if start < 0 or start > _rl2 then
        local _cn = S._cur_node
        local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
        io.stderr:write("CMake Error at " .. _loc .. " (string):\n  string begin index: " .. tostring(math.floor(start)) .. " is out of range 0 - " .. tostring(_rl2) .. "\n\n")
        S.send_error = true
        set_var(outvar, "")
        if _ep2_on then _list_acc(_str_key, _str_t0) end
        return
      end
      local _want = (len < 0) and (_rl2 - start) or len
      local _acc = {}
      local _pos = 0
      for _, _pp in ipairs(inp.parts) do
        if _want <= 0 then break end
        local _pl = #_pp
        if _pos + _pl > start then
          local _off = math.max(0, start - _pos)
          local _take = math.min(_pl - _off, _want)
          _acc[#_acc+1] = _pp:sub(_off + 1, _off + _take)
          _want = _want - _take
        end
        _pos = _pos + _pl
      end
      set_var(outvar, table.concat(_acc, ""))
      if _ep2_on then _list_acc(_str_key, _str_t0) end
      return
    end
    local s = tostring(inp)
    if start < 0 or start > #s then
      local _cn = S._cur_node
      local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
      io.stderr:write("CMake Error at " .. _loc .. " (string):\n  string begin index: " .. tostring(math.floor(start)) .. " is out of range 0 - " .. tostring(#s) .. "\n\n")
      S.send_error = true
      set_var(outvar, "")
      return
    end
    if len < 0 then set_var(outvar, s:sub(start + 1))
    else set_var(outvar, s:sub(start + 1, start + len)) end
  elseif sub == "FIND" then
    local outvar, inp, needle = args[4], args[2], args[3]
    if S._is_rope(inp) then
      local _ndl = tostring(needle)
      local _found = -1
      if _ndl ~= "" then
        local _carry = ""
        local _pos2 = 0
        for _, _pp in ipairs(inp.parts) do
          local _win = _carry .. _pp
          local _f = _win:find(_ndl, 1, true)
          if _f then _found = _pos2 - #_carry + _f - 1; break end
          if #_ndl > 1 then _carry = _win:sub(-(#_ndl - 1)) else _carry = "" end
          _pos2 = _pos2 + #_pp
        end
      end
      set_var(outvar, tostring(_found))
    else
      local plain = tostring(inp):find(tostring(needle), 1, true)
      set_var(outvar, tostring(plain and plain - 1 or -1))
    end
  elseif sub == "APPEND" then
    local var = args[2]
    local parts = {}; for i = 3, #args do parts[#parts+1] = tostring(args[i]) end
    if #parts > 0 then
      -- Read the raw scope value without flattening when possible.
      local _raw, _ridx, _rpres = _resolve_name(var)
      local _base = nil
      if _rpres and _raw ~= _UNDEF and _raw ~= nil then _base = _raw
      else _base = cache_vars[var] end
      if _is_future(_base) then _base = _materialize_future(_base) end
      set_var(var, S._rope_append_node(_base, parts))
    end
  elseif sub == "PREPEND" then
    local var = args[2]; local cur = get_var(var) or ""
    local parts = {}; for i = 3, #args do parts[#parts+1] = tostring(args[i]) end
    if #parts > 0 then set_var(var, table.concat(parts, "") .. cur) end
  elseif sub == "JOIN" then
    local glue, outvar = args[2], args[3]
    local parts = {}; for i = 4, #args do parts[#parts+1] = tostring(args[i]) end
    set_var(outvar, table.concat(parts, glue))
  elseif sub == "STRIP" then
    set_var(args[3], (tostring(args[2] or ""):gsub("^%s+", ""):gsub("%s+$", "")))
  elseif sub == "MAKE_C_IDENTIFIER" then
    -- string(MAKE_C_IDENTIFIER <input> <outvar>): replace each byte
    -- outside [A-Za-z0-9_] with '_', prefix '_' when the result starts
    -- with a digit. Empty input gives an empty result.
    local _inp = tostring(args[2] or "")
    local _ident = _inp:gsub("[^%w_]", "_")
    if _ident ~= "" and _ident:sub(1, 1):match("%d") then _ident = "_" .. _ident end
    set_var(args[3], _ident)
  elseif sub == "MD5" or sub == "SHA1" or sub == "SHA224" or sub == "SHA256" or sub == "SHA384" or sub == "SHA512" then
    -- string(<HASH> <outvar> <input...>): native digest in engine.c.
    local _inp = ""
    do local _parts = {}; for i = 3, #args do _parts[#_parts+1] = tostring(args[i]) end; _inp = table.concat(_parts, "") end
    set_var(args[2], repl.hash(sub:lower(), _inp))
  elseif sub == "UUID" then
    -- string(UUID <outvar> NAMESPACE <ns> NAME <name> TYPE SHA1|MD5 [OUTPUT_VARIABLE <var>])
    -- Upstream: without OUTPUT_VARIABLE the outvar is the first arg slot
    -- after UUID in the old form? Current CMake: string(UUID <variable>
    -- NAMESPACE ... NAME ... TYPE ...). OUTPUT_VARIABLE renames output.
    local _outvar = args[2]
    local _ns, _name, _type, _ov = "", "", "SHA1", nil
    local _i = 3
    while _i <= #args do
      local _a = tostring(args[_i]):upper()
      if _a == "NAMESPACE" then _ns = tostring(args[_i+1] or ""); _i = _i + 2
      elseif _a == "NAME" then _name = tostring(args[_i+1] or ""); _i = _i + 2
      elseif _a == "TYPE" then _type = tostring(args[_i+1] or "SHA1"):upper(); _i = _i + 2
      elseif _a == "OUTPUT_VARIABLE" then _ov = args[_i+1]; _i = _i + 2
      else _i = _i + 1 end
    end
    local _uuid = repl.uuid(_ns, _name, _type)
    if _ov then set_var(_ov, _uuid) end
    set_var(_outvar, _uuid)
    set_var("CMAKE_MATCH_0", _uuid)
  elseif sub == "COMPARE" then
    local op = tostring(args[2] or ""):upper()
    local a, b, outvar = tostring(args[3] or ""), tostring(args[4] or ""), args[5]
    local r = false
    if op == "EQUAL" then r = (a == b)
    elseif op == "NOTEQUAL" then r = (a ~= b)
    elseif op == "LESS" then r = (a < b)
    elseif op == "GREATER" then r = (a > b)
    elseif op == "LESS_EQUAL" then r = (a <= b)
    elseif op == "GREATER_EQUAL" then r = (a >= b) end
    if outvar then set_var(outvar, r and "TRUE" or "FALSE") end
  elseif sub == "HEX" then
    local inp = tostring(args[2] or "")
    local out = {}
    for i = 1, #inp do out[#out+1] = string.format("%02x", inp:byte(i)) end
    set_var(args[3], table.concat(out))
  elseif sub == "REPEAT" then
    local str = tostring(args[2] or "")
    local n = tonumber(args[3]) or 0
    if n < 0 then n = 0 end
    set_var(args[4], string.rep(str, math.floor(n)))
  elseif sub == "TIMESTAMP" then
    local outvar = args[2]
    local fmt = tostring(args[3] or "%Y-%m-%dT%H:%M:%S")
    local utc = tostring(args[4] or ""):upper() == "UTC"
    local function ts_error(msg)
      local _cn = S._cur_node
      local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
      error("CMake Error at " .. _loc .. " (string):\n  " .. msg, 0)
    end
    local epoch = nil
    local sde = _get_env("SOURCE_DATE_EPOCH")
    if sde ~= nil and sde ~= "" then
      if not sde:match("^-?%d+$") then ts_error("Cannot parse SOURCE_DATE_EPOCH as integer") end
      epoch = tonumber(sde)
    end
    local frac6 = "000000"
    if epoch == nil then
      local _nsout = repl.execute({"sh", "-c", "date +%N"})
      local _ns = tostring(_nsout or ""):match("%d+")
      if _ns then frac6 = _ns:sub(1, 6) end
      epoch = os.time()
    end
    local tt
    if utc then tt = os.date("!*t", epoch) else tt = os.date("*t", epoch) end
    if not tt then ts_error("Cannot format timestamp") end
    local month_full = {"January","February","March","April","May","June","July","August","September","October","November","December"}
    local month_abbr = {"Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"}
    local day_full = {"Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"}
    local day_abbr = {"Sun","Mon","Tue","Wed","Thu","Fri","Sat"}
    local function week_U()
      local jan1 = os.date(utc and "!*t" or "*t", os.time({year = tt.year, month = 1, day = 1, hour = 0, min = 0, sec = 0}))
      local jan1_wday = jan1.wday - 1
      local yday0 = tt.yday - 1
      return math.floor((yday0 + jan1_wday) / 7)
    end
    local function is_leap(y) return (y % 4 == 0 and y % 100 ~= 0) or (y % 400 == 0) end
    local function week_V()
      local function iso_wday(wday1) return (wday1 + 5) % 7 + 1 end
      local function jan1(year)
        return os.date(utc and "!*t" or "*t", os.time({year = year, month = 1, day = 1, hour = 0, min = 0, sec = 0}))
      end
      -- Thursday (0-based yday) of the week containing a given yday0/wday
      local function thu_yday0(yday0, wday1) return yday0 + (4 - iso_wday(wday1)) end
      local thu = thu_yday0(tt.yday - 1, tt.wday)
      local iso_year = tt.year
      local days_in_year = is_leap(tt.year) and 366 or 365
      if thu < 0 then iso_year = tt.year - 1
      elseif thu >= days_in_year then iso_year = tt.year + 1 end
      local j1 = jan1(iso_year)
      local first_thu = thu_yday0(0, j1.wday)
      if first_thu < 0 then first_thu = first_thu + 7 end
      local thu_abs
      if iso_year == tt.year then thu_abs = thu
      elseif iso_year == tt.year + 1 then thu_abs = thu - days_in_year
      else thu_abs = thu + (is_leap(tt.year - 1) and 366 or 365) end
      return math.floor((thu_abs - first_thu) / 7) + 1
    end
    local hour12 = tt.hour % 12
    if hour12 == 0 then hour12 = 12 end
    local replacements = {
      Y = string.format("%04d", tt.year), y = string.format("%02d", tt.year % 100),
      m = string.format("%02d", tt.month), b = month_abbr[tt.month], B = month_full[tt.month],
      d = string.format("%02d", tt.day), H = string.format("%02d", tt.hour),
      I = string.format("%02d", hour12), M = string.format("%02d", tt.min), S = string.format("%02d", tt.sec),
      f = frac6, A = day_full[tt.wday], a = day_abbr[tt.wday],
      j = string.format("%03d", tt.yday), w = tostring(tt.wday - 1),
      U = string.format("%02d", week_U()), V = string.format("%02d", week_V()),
      s = tostring(math.floor(epoch)), p = (tt.hour < 12 and "AM" or "PM"),
      Z = utc and "GMT" or tostring(os.date("%Z", epoch) or ""),
      z = utc and "+0000" or tostring(os.date("%z", epoch) or ""),
      ["%"] = "%",
    }
    local out_txt = fmt:gsub("%%(.)", function(code)
      local r = replacements[code]
      if r == nil then return "%" .. code end
      return r
    end)
    set_var(outvar, out_txt)
  elseif sub == "JSON" then
    local function json_error(msg)
      local _cn = S._cur_node
      local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
      error("CMake Error at " .. _loc .. " (string):\n  " .. msg, 0)
    end
    if #args < 2 then json_error("string sub-command JSON missing out-var argument.") end
    local outvar = args[2]
    local errvar = nil
    local mode = nil; local mode_i = nil
    do
      local i = 3
      while i <= #args do
        if args[i] == "ERROR_VARIABLE" then errvar = args[i+1]; i = i + 2
        else
          if mode == nil then mode = args[i]; mode_i = i end
          i = i + 1
        end
      end
    end
    if mode == nil then json_error("string sub-command JSON missing mode argument.") end
    local modes = {GET=1, TYPE=1, MEMBER=1, LENGTH=1, REMOVE=1, SET=1, EQUAL=1}
    if not modes[mode] then
      json_error("string sub-command JSON got an invalid mode '" .. tostring(mode) .. "', expected one of GET,\n  TYPE, MEMBER, LENGTH, REMOVE, SET, EQUAL.")
    end
    local function fail(msg, notfound_key)
      if errvar then
        set_var(errvar, msg)
        set_var(outvar, notfound_key and (tostring(notfound_key) .. "-NOTFOUND") or "")
      else
        json_error(msg)
      end
    end
    local function type_name(v)
      if v == nil or v == JSON_NULL then return "NULL" end
      if type(v) == "boolean" then return "BOOLEAN" end
      if type(v) == "number" then return "NUMBER" end
      if type(v) == "string" then return "STRING" end
      if type(v) == "table" then return v.__json_obj and "OBJECT" or "ARRAY" end
      return "STRING"
    end
    local function type_name_lower(v)
      local tn = type_name(v)
      if tn == "NULL" then return "null" end
      if tn == "BOOLEAN" then return "bool" end
      if tn == "NUMBER" then return "number" end
      if tn == "STRING" then return "string" end
      if tn == "ARRAY" then return "array" end
      return "object"
    end
    local function dump_json(v, indent)
      indent = indent or ""
      if v == nil or v == JSON_NULL then return "null" end
      if type(v) == "boolean" then return v and "true" or "false" end
      if type(v) == "number" then
        if v == math.floor(v) then return string.format("%d", v) end
        return tostring(v)
      end
      if type(v) == "string" then
        local esc = v:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t"):gsub("\b", "\\b"):gsub("\f", "\\f")
        return '"' .. esc .. '"'
      end
      if type(v) == "table" and v.__json_obj then
        local keys = {}
        for k in pairs(v) do if k ~= "__json_obj" then keys[#keys+1] = tostring(k) end end
        table.sort(keys)
        if #keys == 0 then return "{}" end
        local inner = indent .. "  "
        local parts = {}
        for _, k in ipairs(keys) do parts[#parts+1] = inner .. dump_json(k, inner) .. " : " .. dump_json(v[k], inner) end
        return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
      end
      if type(v) == "table" then
        if #v == 0 then return "[]" end
        local inner = indent .. "  "
        local parts = {}
        for i = 1, #v do parts[#parts+1] = inner .. dump_json(v[i], inner) end
        return "[\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "]"
      end
      return ""
    end
    local function scalar_string(v)
      if v == nil or v == JSON_NULL then return "" end
      if type(v) == "boolean" then return v and "ON" or "OFF" end
      if type(v) == "number" then
        if v == math.floor(v) then return string.format("%d", v) end
        return tostring(v)
      end
      if type(v) == "string" then return v end
      return dump_json(v)
    end
    if mode == "EQUAL" then
      local a = json_parse(tostring(args[mode_i+1] or ""))
      local b = json_parse(tostring(args[mode_i+2] or ""))
      set_var(outvar, (a ~= nil and b ~= nil and json_equal(a, b)) and "ON" or "OFF")
      if errvar then set_var(errvar, "") end
      return
    end
    local jsonstr = tostring(args[mode_i+1] or "")
    if args[mode_i+1] == nil then json_error("string sub-command JSON missing json string argument.") end
    local root = json_parse(jsonstr)
    if root == nil then
      fail("string sub-command JSON given invalid JSON string")
      return
    end
    local path = {}
    local path_end = #args
    if mode == "SET" then path_end = #args - 1 end
    for i = mode_i + 2, path_end do
      if args[i] ~= "ERROR_VARIABLE" and (i < 2 or args[i-1] ~= "ERROR_VARIABLE") then
        path[#path+1] = tostring(args[i])
      end
    end
    local function path_key()
      return table.concat(path, "-")
    end
    local function navigate(rootv, pathlist, for_set)
      local cur = rootv
      for pi, key in ipairs(pathlist) do
        local tn = type_name(cur)
        if tn == "OBJECT" then
          if cur[key] == nil and not (pi <= #pathlist and false) then
            -- distinguish missing key from null value: presence check
            local present = false
            for kk in pairs(cur) do if kk == key then present = true end end
            if not present then
              if for_set then cur[key] = nil
              else return nil, "member '" .. key .. "' not found", path_key() end
            end
          end
          cur = cur[key]
        elseif tn == "ARRAY" then
          local idx = tonumber(key)
          if idx == nil then
            return nil, "invalid path '" .. table.concat(pathlist, " ") .. "', need element of OBJECT or ARRAY type to lookup '" .. key .. "' got ARRAY", path_key()
          end
          if idx >= #cur or idx < 0 then
            if for_set and idx == #cur then cur[#cur+1] = nil
            else return nil, "expected an index less than " .. #cur .. " got '" .. key .. "'", path_key() end
          end
          cur = cur[idx + 1]
        else
          return nil, "invalid path '" .. table.concat(pathlist, " ") .. "', need element of OBJECT or ARRAY type to lookup '" .. key .. "' got " .. tn, path_key()
        end
      end
      return cur
    end
    if mode == "GET" then
      if #path == 0 then
        set_var(outvar, dump_json(root))
        if errvar then set_var(errvar, "") end
        return
      end
      -- presence-aware walk
      local cur = root
      for pi, key in ipairs(path) do
        local tn = type_name(cur)
        if tn == "OBJECT" then
          local present = false
          for kk in pairs(cur) do if kk == key then present = true end end
          if not present then fail("member '" .. key .. "' not found", path_key()); return end
          cur = cur[key]
        elseif tn == "ARRAY" then
          local idx = tonumber(key)
          if idx == nil or idx < 0 or idx >= #cur then
            fail("expected an index less than " .. #cur .. " got '" .. key .. "'", path_key()); return
          end
          cur = cur[idx + 1]
        else
          fail("invalid path '" .. table.concat(path, " ") .. "', need element of OBJECT or ARRAY type to lookup '" .. key .. "' got " .. tn, path_key()); return
        end
      end
      set_var(outvar, scalar_string(cur))
      if errvar then set_var(errvar, "") end
    elseif mode == "TYPE" then
      local cur, errmsg, nk = navigate(root, path)
      if errmsg then fail(errmsg, nk); return end
      set_var(outvar, type_name(cur))
      if errvar then set_var(errvar, "") end
    elseif mode == "LENGTH" then
      local cur, errmsg, nk = navigate(root, path)
      if errmsg then fail(errmsg, nk); return end
      local tn = type_name(cur)
      if tn == "ARRAY" then set_var(outvar, tostring(#cur))
      elseif tn == "OBJECT" then
        local cnt = 0
        -- deterministic length only; MEMBER order is sorted by CMake
        for _k in pairs(cur) do if _k ~= "__json_obj" then cnt = cnt + 1 end end
        set_var(outvar, tostring(cnt))
      else
        fail("LENGTH needs to be called with an element of type ARRAY or OBJECT, got " .. tn, #path > 0 and path_key() or nil); return
      end
      if errvar then set_var(errvar, "") end
    elseif mode == "MEMBER" then
      local idx = tonumber(path[#path])
      local parent_path = {}
      for i = 1, #path - 1 do parent_path[#parent_path+1] = path[i] end
      local cur, errmsg, nk = navigate(root, parent_path)
      if errmsg then fail(errmsg, nk); return end
      if type_name(cur) == "OBJECT" then
        local keys = {}
        for k in pairs(cur) do if k ~= "__json_obj" then keys[#keys+1] = tostring(k) end end
        table.sort(keys)
        if idx == nil or idx < 0 or idx >= #keys then
          fail("expected an index less than " .. #keys .. " got '" .. tostring(path[#path]) .. "'", path_key()); return
        end
        set_var(outvar, keys[idx + 1])
      elseif type_name(cur) == "ARRAY" then
        if idx == nil or idx < 0 or idx >= #cur then
          fail("expected an index less than " .. #cur .. " got '" .. tostring(path[#path]) .. "'", path_key()); return
        end
        set_var(outvar, tostring(idx))
      else
        fail("MEMBER needs to be called with an element of type ARRAY or OBJECT, got " .. type_name(cur), path_key()); return
      end
      if errvar then set_var(errvar, "") end
    elseif mode == "REMOVE" then
      local cur, errmsg, nk = navigate(root, path)
      if errmsg and not (type_name(root) == "OBJECT" or type_name(root) == "ARRAY") then fail(errmsg, nk); return end
      local parent_path = {}
      for i = 1, #path - 1 do parent_path[#parent_path+1] = path[i] end
      local parent, perr, pnk = navigate(root, parent_path)
      if perr then fail(perr, pnk); return end
      local last = path[#path]
      if type_name(parent) == "OBJECT" then
        local present = false
        for kk in pairs(parent) do if kk == last then present = true end end
        if not present then fail("member '" .. last .. "' not found", path_key()); return end
        parent[last] = nil
      elseif type_name(parent) == "ARRAY" then
        local idx = tonumber(last)
        if idx == nil or idx < 0 or idx >= #parent then
          fail("expected an index less than " .. #parent .. " got '" .. tostring(last) .. "'", path_key()); return
        end
        table.remove(parent, idx + 1)
      else
        fail("invalid path '" .. table.concat(path, " ") .. "', need element of OBJECT or ARRAY type to lookup '" .. tostring(last) .. "' got " .. type_name(parent), path_key()); return
      end
      set_var(outvar, dump_json(root))
      if errvar then set_var(errvar, "") end
    elseif mode == "SET" then
      local value_str = tostring(args[#args] or "")
      local val = json_parse(value_str)
      if val == nil then
        local num = tonumber(value_str)
        if num ~= nil then val = num
        elseif value_str == "true" then val = true
        elseif value_str == "false" then val = false
        elseif value_str == "null" then val = nil
        else val = value_str end
      end
      if #path == 0 then
        set_var(outvar, dump_json(val))
        if errvar then set_var(errvar, "") end
        return
      end
      local parent_path = {}
      for i = 1, #path - 1 do parent_path[#parent_path+1] = path[i] end
      local parent, perr, pnk = navigate(root, parent_path)
      if perr then fail(perr, pnk); return end
      local last = path[#path]
      if type_name(parent) == "OBJECT" then
        parent[last] = val
      elseif type_name(parent) == "ARRAY" then
        local idx = tonumber(last)
        if idx == nil then fail("expected an index less than " .. #parent .. " got '" .. tostring(last) .. "'", path_key()); return end
        if idx >= #parent then
          parent[#parent+1] = val
        elseif idx < 0 then
          fail("expected an index less than " .. #parent .. " got '" .. tostring(last) .. "'", path_key()); return
        else
          parent[idx + 1] = val
        end
      else
        fail("invalid path '" .. table.concat(path, " ") .. "', need element of OBJECT or ARRAY type to lookup '" .. tostring(last) .. "' got " .. type_name(parent), path_key()); return
      end
      set_var(outvar, dump_json(root))
      if errvar then set_var(errvar, "") end
    end
  elseif sub == "GENEX" then set_var(args[2], args[3] or "")
  else
    -- unknown string subcommand: warn
    io.stderr:write("cfake: warning: unsupported string(" .. sub .. ")\n")
  end
  if _ep2_on then _list_acc(_str_key, _str_t0) end
end)

-- bit ops: LuaJIT has bit (signed 32-bit), Lua 5.2 has bit32 (unsigned).
-- Normalize to unsigned 32-bit on both so math(EXPR) matches CMake.
local _bit
if bit32 then _bit = bit32
elseif bit then
  _bit = {}
  local function u(x) x = math.floor(x) % 4294967296; if x < 0 then x = x + 4294967296 end; return x end
  _bit.band = function(a, b) return u(bit.band(u(a), u(b))) end
  _bit.bor = function(a, b) return u(bit.bor(u(a), u(b))) end
  _bit.bxor = function(a, b) return u(bit.bxor(u(a), u(b))) end
  _bit.bnot = function(a) return u(bit.bnot(u(a))) end
else _bit = bit32 end
local function _band(a, b) return _bit.band(math.floor(a), math.floor(b)) end
local function _bor(a, b) return _bit.bor(math.floor(a), math.floor(b)) end
local function _bxor(a, b) return _bit.bxor(math.floor(a), math.floor(b)) end
reg("math", function(args, node)
  local function math_error(msg)
    local _cn = node or S._cur_node
    local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
    io.stderr:write("CMake Error at " .. _loc .. " (math):\n  " .. msg .. "\n\n")
    S.send_error = true
    error("__MATH_ERROR__", 0)
  end
  if tostring(args[1] or ""):upper() ~= "EXPR" then
    math_error("math sub-command " .. tostring(args[1] or "") .. " is unknown.")
  end
  local outvar = args[2]
  if not outvar then math_error("math sub-command EXPR given no output variable.") end
  -- trailing OUTPUT_FORMAT <DECIMAL|HEXADECIMAL>
  local fmt = "DECIMAL"
  local expr_args = {}
  local i = 3
  while i <= #args do
    if args[i] == "OUTPUT_FORMAT" then
      local f = tostring(args[i+1] or ""):upper()
      if f ~= "DECIMAL" and f ~= "HEXADECIMAL" then
        math_error("math sub-command EXPR option \"" .. tostring(args[i+1] or "") .. "\" is unknown.")
      end
      fmt = f; i = i + 2
    else
      expr_args[#expr_args+1] = args[i]; i = i + 1
    end
  end
  local expr = table.concat(expr_args, " ")
  -- tokenize
  local toks = {}
  local pos = 1
  while pos <= #expr do
    local c = expr:sub(pos, pos)
    if c:match("%s") then pos = pos + 1
    elseif c:match("%d") then
      local numstr, adv
      if expr:sub(pos, pos + 1):lower() == "0x" then
        numstr = expr:match("^0[xX]([0-9a-fA-F]+)", pos - 1) or expr:match("^0[xX]([0-9a-fA-F]+)", pos)
        local full = expr:match("^0[xX][0-9a-fA-F]+", pos)
        if not full then math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").") end
        toks[#toks+1] = {n = tonumber(full:sub(3), 16) or 0}
        pos = pos + #full
      else
        local full = expr:match("^%d+", pos)
        local v
        if #full > 1 and full:sub(1, 1) == "0" then v = tonumber(full, 8) else v = tonumber(full, 10) end
        if v == nil then math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").") end
        toks[#toks+1] = {n = v}
        pos = pos + #full
      end
    elseif expr:sub(pos, pos + 1) == "<<" then toks[#toks+1] = {op = "<<"}; pos = pos + 2
    elseif expr:sub(pos, pos + 1) == ">>" then toks[#toks+1] = {op = ">>"}; pos = pos + 2
    elseif c:match("[%+%-%*/%%%(%)&|^~]") then toks[#toks+1] = {op = c}; pos = pos + 1
    else
      math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").")
    end
  end
  -- recursive descent: or -> xor -> and -> shift -> add -> mul -> unary -> primary
  local tp = 1
  local function peekop() local tk = toks[tp]; return tk and tk.op end
  local parse_or
  local function parse_primary()
    local tk = toks[tp]
    if not tk then math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").") end
    if tk.op == "(" then
      tp = tp + 1
      local v = parse_or()
      if peekop() ~= ")" then math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").") end
      tp = tp + 1
      return v
    elseif tk.n ~= nil then tp = tp + 1; return tk.n end
    math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").")
  end
  local function parse_unary()
    if peekop() == "-" then tp = tp + 1; return -parse_unary() end
    if peekop() == "+" then tp = tp + 1; return parse_unary() end
    if peekop() == "~" then tp = tp + 1; return _bit.bnot(parse_unary()) end
    return parse_primary()
  end
  local function parse_mul()
    local v = parse_unary()
    while peekop() == "*" or peekop() == "/" or peekop() == "%" do
      local op = peekop(); tp = tp + 1
      local r = parse_unary()
      if op == "*" then v = v * r
      elseif op == "/" then
        if r == 0 then math_error("math cannot evaluate the expression: \"" .. expr .. "\": divide by zero.") end
        local _q = v / r
        v = _q >= 0 and math.floor(_q) or math.ceil(_q)
      else
        if r == 0 then math_error("math cannot evaluate the expression: \"" .. expr .. "\": divide by zero.") end
        v = v % r
        -- Lua % is floor-mod; adjust to C remainder sign of dividend:
        if v ~= 0 and ((v < 0) ~= ((v / r) < 0)) then v = v - r end
      end
    end
    return v
  end
  local function parse_add()
    local v = parse_mul()
    while peekop() == "+" or peekop() == "-" do
      local op = peekop(); tp = tp + 1
      local r = parse_mul()
      if op == "+" then v = v + r else v = v - r end
    end
    return v
  end
  local function parse_shift()
    local v = parse_add()
    while peekop() == "<<" or peekop() == ">>" do
      local op = peekop(); tp = tp + 1
      local r = parse_add()
      if op == "<<" then v = v * (2 ^ r) else v = math.floor(v / (2 ^ r)) end
    end
    return v
  end
  local function parse_and()
    local v = parse_shift()
    while peekop() == "&" do tp = tp + 1; local r = parse_shift(); v = _band(v, r) end
    return v
  end
  local function parse_xor()
    local v = parse_and()
    while peekop() == "^" do tp = tp + 1; local r = parse_and(); v = _bxor(v, r) end
    return v
  end
  parse_or = function()
    local v = parse_xor()
    while peekop() == "|" do tp = tp + 1; local r = parse_xor(); v = _bor(v, r) end
    return v
  end
  local result = parse_or()
  if tp <= #toks then math_error("math cannot parse the expression: \"" .. expr .. "\": syntax error, unexpected end of file (" .. tostring(#expr) .. ").") end
  result = math.floor(result)
  if fmt == "HEXADECIMAL" then
    if result >= 0 then set_var(outvar, "0x" .. string.format("%x", result))
    else set_var(outvar, "-0x" .. string.format("%x", -result)) end
  else
    set_var(outvar, tostring(result))
  end
end)

reg("separate_arguments", function(args)
  local var = args[1]; local unix = false
  for _, a in ipairs(args) do if a == "UNIX_COMMAND" then unix = true end end
  local s = get_var(var) or ""
  local out = {}
  for tok in tostring(s):gmatch("%S+") do out[#out+1] = tok end
  set_var(var, join_list(out))
end)

-- file()
local function ls_glob(pattern)
  S._prof_counts.globs = S._prof_counts.globs + 1
  local out = {}
  if repl.glob then
    local tab = repl.glob(pattern)
    if tab then for i = 1, #tab do out[i] = (tostring(tab[i]):gsub("/%./", "/"):gsub("/%.$", "")) end end
    return out
  end
  local q = pattern:gsub("'", "'\\''")
  local h = io.popen("ls -d -- " .. q .. " 2>/dev/null")
  if h then for line in h:lines() do out[#out+1] = (line:gsub("/%./", "/"):gsub("/%.$", "")) end; h:close() end
  return out
end
file_exists = function(p) if repl.file_exists then return repl.file_exists(p) end local f = io.open(p, "r"); if not f then return false end; local ok = f:read(0); f:close(); return ok ~= nil end
local function is_dir(p)
  if repl.is_dir then return repl.is_dir(p) end
  local h = io.popen("test -d '" .. tostring(p):gsub("'", "'\\''") .. "' && echo y"); local o = h:read("*a"); h:close(); return o ~= nil and o:find("y") ~= nil
end
local _mkdir_done = {}
local _mkdir_order = {}
local function mkdir_p2(p)
  p = tostring(p)
  if _mkdir_done[p] then return end
  _mkdir_done[p] = true
  _mkdir_order[#_mkdir_order+1] = p
  while #_mkdir_order > 2048 do _mkdir_done[table.remove(_mkdir_order, 1)] = nil end
  if repl.mkdir_p then repl.mkdir_p(p); return end
  local q = p:gsub("'", "'\\''")
  local h = io.popen("mkdir -p -- '" .. q .. "'"); if h then h:close() end
end
local _read_cache = {}
local _read_cache_order = {}
local _READ_CACHE_MAX = 2048
read_all = function(p)
  local _t_fl0 = _ep2_on and _now() or 0
  S._prof_counts.reads = S._prof_counts.reads + 1
  local _c = _read_cache[p]
  if _c ~= nil then if _ep2_on then _ep2_n.file_t = _ep2_n.file_t + 1 end; if _c == false then return nil else return _c end end
  local s = nil
  if repl.read_file then s = repl.read_file(tostring(p)) end
  if s == nil then local f = io.open(p, "r"); if not f then _read_cache[p] = false; if _ep2_on then _prof_acc("file_t", _t_fl0); _ep2_n.file_t = _ep2_n.file_t + 1 end; return nil end; s = f:read("*a"); f:close() end
  if _ep2_on then _prof_acc("file_t", _t_fl0); _ep2_n.file_t = _ep2_n.file_t + 1 end
  _read_cache[p] = s
  _read_cache_order[#_read_cache_order+1] = p
  while #_read_cache_order > _READ_CACHE_MAX do
    local _old = table.remove(_read_cache_order, 1)
    _read_cache[_old] = nil
  end
  return s
end
local function read_cache_invalidate(p)
  _read_cache[p] = nil
  if S._parse_cache then S._parse_cache[p] = nil end
  local _tc = S._mem_tables and S._mem_tables.transpile
  if _tc then _tc[p] = nil end
end
local substitute_config
local function write_all(p, s)
  read_cache_invalidate(p)
  if repl.write_file then
    local _ok = repl.write_file(tostring(p), tostring(s), false)
    if _ok then return true end
  end
  local d = dirname(p); if d ~= "." then mkdir_p2(d) end
  local f = io.open(p, "w"); if f then f:write(s); f:close(); return true end; return false
end
local function copy_file(src, dst)
  if repl.copy_file and repl.copy_file(tostring(src), tostring(dst)) then read_cache_invalidate(dst); return end
  local data = read_all(src); if data == nil then
    local h = io.popen("cp -- '" .. src:gsub("'", "'\\''") .. "' '" .. dst:gsub("'", "'\\''") .. "'"); if h then h:close() end; return
  end
  write_all(dst, data)
end

reg("exec_program", function(args)
  local prog = args[1]
  local pargs = {}
  local outvar = nil; local retvar = nil
  local i = 2
  local mode = nil
  while i <= #args do
    local a = args[i]
    if a == "ARGS" then mode = "args"
    elseif a == "OUTPUT_VARIABLE" then outvar = args[i+1]; mode = "out"; i = i + 1
    elseif a == "RETURN_VALUE" then retvar = args[i+1]; mode = "ret"; i = i + 1
    elseif mode == "args" or mode == nil then pargs[#pargs+1] = a
    end
    i = i + 1
  end
  local cmd = {tostring(prog or "")}
  for _, x in ipairs(pargs) do cmd[#cmd+1] = tostring(x) end
  -- Shell-string form: exec_program("prog args 2>/dev/null" ...)
  -- with no ARGS keyword. Oracle runs it through the shell.
  -- A single argv entry containing spaces is not a program name.
  if #pargs == 0 and tostring(prog or ""):find("%s") then
    cmd = {"sh", "-c", tostring(prog)}
  end
  -- ${CMAKE_COMMAND} -E ... at configure time: translate like
  -- script_mode_command does for build-time commands. Without
  -- this the literal cfake path is executed with -E args and
  -- fails silently (libyajl header copy).
  local _sc = script_mode_command(cmd)
  if _sc then cmd = {"sh", "-c", _sc} end
  local out, rc = repl.execute(cmd)
  -- Oracle exec_program strips trailing whitespace/newlines from
  -- OUTPUT_VARIABLE. Without it, destinations built from the
  -- output (install DESTINATION ${plugindir}) embed a newline
  -- and corrupt the generated Makefile (skype4pidgin).
  if out then out = out:gsub("%s+$", "") end
  if outvar then set_var(outvar, out or "") end
  if retvar then set_var(retvar, tostring(rc or 0)) end
end)
reg("site_name", function(args)
  local var = args[1]
  if not var then return end
  local h = io.popen("uname -n 2>/dev/null")
  local name = h and h:read("*a") or ""
  if h then h:close() end
  name = tostring(name):gsub("%s+$", "")
  if name == "" then name = "localhost" end
  set_var(var, name)
end)
reg("make_directory", function(args)
  for i = 1, #args do mkdir_p2(tostring(args[i])) end
end)
-- write_file(path content...): undocumented alias that oracle
-- accepts as file(WRITE ...). Neovim generates *.test-include.c
-- units with it. Delegate to the file handler.
reg("write_file", function(args)
  local _a = {"WRITE"}
  for i = 1, #args do _a[#_a+1] = args[i] end
  commands["file"](_a, nil)
end)
reg("file", function(args)
  local sub = tostring(args[1] or ""):upper()
  local _fsub_t0 = _ep2_on and _now() or 0
  local _fkey = (_ep2_on and sub ~= "") and sub or nil
  -- Mutating file subcommands must not race pending check probes:
  -- oracle runs check_c_source_compiles inline, so a later
  -- file(REMOVE conftest.map) must not delete the map before the
  -- deferred probe link reads it (libjpeg-turbo version-script check).
  -- Drain queued probe jobs before touching the filesystem.
  if sub == "WRITE" or sub == "APPEND" or sub == "REMOVE" or sub == "REMOVE_RECURSE"
     or sub == "RENAME" or sub == "TOUCH" or sub == "COPY" or sub == "COPY_IF_DIFFERENT"
     or sub == "COPY_DIRECTORY" or sub == "DELETE" or sub == "MAKE_DIRECTORY" then
    if repl.job_pending and repl.job_pending() > 0 then repl.job_drain() end
  end
  if sub == "MAKE_DIRECTORY" then
    for i = 2, #args do mkdir_p2(tostring(args[i])) end
  elseif sub == "GLOB" then
    local outvar = args[2]; local patterns = {}
    local follow = false; local recurse = false; local pats = {}
    for i = 3, #args do
      local a = args[i]
      if a == "FOLLOW_SYMLINKS" then follow = true
      elseif a == "GLOB_RECURSE" then recurse = true
      elseif a == "LIST_DIRECTORIES" then -- ignore flag
      else pats[#pats+1] = a end
    end
    -- RELATIVE handling: file(GLOB var RELATIVE dir pat...)
    local rel = nil
    for i = 3, #args - 1 do if args[i] == "RELATIVE" then rel = args[i+1] end end
    local results = {}
    -- relative glob patterns resolve in the current source dir (cmake rule)
    for _pi, _pp in ipairs(pats) do if _pp:sub(1,1) ~= "/" then pats[_pi] = cur_dir().src .. "/" .. _pp end end
    for _, pat in ipairs(pats) do
      if pat ~= "RELATIVE" and pat ~= rel then
        for _, f in ipairs(ls_glob(pat)) do results[#results+1] = f end
        if recurse then
          -- expand: find files matching basename pattern under globbed dirs; crude: use find on dirname part
          local fake = pat
          -- find . -name '<base>' style
          local base = basename(pat)
          local root = dirname(pat)
          local h = io.popen("find -- '" .. root:gsub("'", "'\\''") .. "' -name '" .. base:gsub("'", "'\\''") .. "' 2>/dev/null | sort")
          if h then for line in h:lines() do results[#results+1] = line end; h:close() end
          -- dedupe glob+find overlap
        end
      end
    end
    -- dedupe + sort
    local seen = {}; local uniq = {}
    for _, r in ipairs(results) do if not seen[r] then seen[r] = true; uniq[#uniq+1] = r end end
    table.sort(uniq)
    if rel then
      for i, r in ipairs(uniq) do
        if r:sub(1, #rel + 1) == rel .. "/" then uniq[i] = r:sub(#rel + 2) end
      end
    end
    set_var(outvar, join_list(uniq))
  elseif sub == "GLOB_RECURSE" then
    local outvar = args[2]; local pats = {}
    local _follow = false
    local _i = 3
    while _i <= #args do
      local _a = args[_i]
      if _a == "FOLLOW_SYMLINKS" then _follow = true; _i = _i + 1
      elseif _a == "LIST_DIRECTORIES" then _i = _i + 1
      elseif _a == "RELATIVE" then _i = _i + 2
      else pats[#pats+1] = _a; _i = _i + 1 end
    end
    local rel = nil
    for i = 3, #args - 1 do if args[i] == "RELATIVE" then rel = args[i+1] end end
    local results = {}
    for _pi, _pp in ipairs(pats) do if _pp:sub(1,1) ~= "/" then pats[_pi] = cur_dir().src .. "/" .. _pp end end
    -- One C walk per distinct root. The walk returns matched files
    -- only, so the old per-path dedupe scan is gone. The static
    -- prefix, the base pattern, and the follow flag key the walk.
    -- A walk follows symlinked dirs only with FOLLOW_SYMLINKS and
    -- reports symlinked files only in that mode, like find -type f.
    for _, pat in ipairs(pats) do
      if pat ~= rel then
        local _basepat = basename(pat)
        local _dpat = dirname(pat)
        local _roots = {}
        if _dpat:find("[*?%[]") then
          for _, _sd in ipairs(ls_glob(_dpat)) do
            if is_dir(_sd) then _roots[#_roots+1] = _sd end
          end
        else
          _roots[1] = _dpat
        end
        local _seen_root = {}
        for _, _root in ipairs(_roots) do
          if not _seen_root[_root] then
            _seen_root[_root] = true
            if repl.find_files then
              for _, _f in ipairs(repl.find_files(_root, _basepat, _follow)) do results[#results+1] = _f end
            else
              local _h = io.popen("find -- '" .. _root:gsub("'", "'\\''") .. "' -type f -name '" .. _basepat:gsub("'", "'\\''") .. "' 2>/dev/null | sort")
              if _h then for _line in _h:lines() do results[#results+1] = _line end; _h:close() end
            end
          end
        end
        for _, f in ipairs(ls_glob(pat)) do if not (repl.is_symlink and repl.is_symlink(f) and not _follow) then results[#results+1] = f end end
      end
    end
    do
      local _seen = {}; local _uniq = {}
      for _, _r in ipairs(results) do if not _seen[_r] then _seen[_r] = true; _uniq[#_uniq+1] = _r end end
      results = _uniq
    end
    table.sort(results)
    if rel then for i, r in ipairs(results) do if r:sub(1, #rel + 1) == rel .. "/" then results[i] = r:sub(#rel + 2) end end end
    set_var(outvar, join_list(results))
  elseif sub == "WRITE" then
    local path = args[2]; local parts = {}; for i = 3, #args do parts[#parts+1] = tostring(args[i]) end
    if path and tostring(path):sub(1,1) ~= "/" then path = (cur_dir() and cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. tostring(path) end
    write_all(path, (table.concat(parts, ""):gsub("\001", ";")))
    if CFAKE_BUILDDIR and tostring(path):sub(1, #CFAKE_BUILDDIR) == CFAKE_BUILDDIR then S._genhdr_seen = S._genhdr_seen or {}; if not S._genhdr_seen[tostring(path)] then S._genhdr_seen[tostring(path)] = true; gen_headers[#gen_headers+1] = tostring(path) end end
  elseif sub == "APPEND" then
    local path = args[2]; local parts = {}; for i = 3, #args do parts[#parts+1] = tostring(args[i]) end
    if path and tostring(path):sub(1,1) ~= "/" then path = (cur_dir() and cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. tostring(path) end
    local _adata = (table.concat(parts, ""):gsub("\001", ";"))
    if repl.write_file then repl.write_file(tostring(path), _adata, true) else local f = io.open(path, "a"); if f then f:write(_adata); f:close() end end; read_cache_invalidate(path)
    if CFAKE_BUILDDIR and tostring(path):sub(1, #CFAKE_BUILDDIR) == CFAKE_BUILDDIR then S._genhdr_seen = S._genhdr_seen or {}; if not S._genhdr_seen[tostring(path)] then S._genhdr_seen[tostring(path)] = true; gen_headers[#gen_headers+1] = tostring(path) end end
  elseif sub == "READ" then
    local path, outvar = args[2], args[3]
    if path and tostring(path):sub(1,1) ~= "/" and not file_exists(tostring(path)) then
      local cand = (cur_dir() and cur_dir().src or "") .. "/" .. tostring(path)
      if file_exists(cand) then path = cand end
    end
    local data = read_all(path) or ""
    local offset, limit = nil, nil
    for i = 4, #args do
      if args[i] == "OFFSET" then offset = tonumber(args[i+1])
      elseif args[i] == "LIMIT" then limit = tonumber(args[i+1]) end
    end
    if offset then data = data:sub(offset + 1) end
    if limit then data = data:sub(1, limit) end
    set_var(outvar, data)
  elseif sub == "CHMOD" then
    local _files = {}; local _perm = 0; local _in_perm = false
    local _pmap = {OWNER_READ=256, OWNER_WRITE=128, OWNER_EXECUTE=64, GROUP_READ=32, GROUP_WRITE=16, GROUP_EXECUTE=8, WORLD_READ=4, WORLD_WRITE=2, WORLD_EXECUTE=1, SETUID=2048, SETGID=1024, STICKY=512}
    for _i = 2, #args do
      local _a = tostring(args[_i])
      if _a == "PERMISSIONS" then _in_perm = true
      elseif _in_perm then _perm = _perm + (_pmap[_a] or 0)
      else _files[#_files+1] = _a end
    end
    for _, _f in ipairs(_files) do
      local _h = io.popen("chmod " .. string.format("%o", _perm) .. " -- '" .. tostring(_f):gsub("'", "'\\''") .. "' 2>/dev/null"); if _h then _h:close() end
    end
  elseif sub == "CREATE_LINK" then
    local _orig, _link = args[2], args[3]
    local _sym = false
    for _i = 4, #args do if args[_i] == "SYMBOLIC" then _sym = true end end
    if _orig and _link then
      local _h = io.popen((_sym and "ln -sfn -- '" or "ln -fn -- '") .. tostring(_orig):gsub("'", "'\\''") .. "' '" .. tostring(_link):gsub("'", "'\\''") .. "' 2>/dev/null"); if _h then _h:close() end
    end
  elseif sub == "MAKE_DIRECTORY" then
    for i = 2, #args do mkdir_p2(args[i]) end
  elseif sub == "INSTALL" then
    -- file(INSTALL files... DESTINATION <dir> [TYPE <type>] [FILES_MATCHING ...] [PATTERN ...])
    -- Configure-time copy into the build tree (relative DESTINATION resolves in binary dir).
    local dest = nil; local srcs = {}; local _ci = 2
    while _ci <= #args do
      local _ca = args[_ci]
      if _ca == "DESTINATION" then dest = args[_ci+1]; _ci = _ci + 2
      elseif _ca == "TYPE" then _ci = _ci + 2
      elseif _ca == "FILES_MATCHING" or _ca == "USE_SOURCE_PERMISSIONS" or _ca == "NO_SOURCE_PERMISSIONS" then _ci = _ci + 1
      elseif _ca == "PATTERN" then _ci = _ci + 2; if args[_ci] == "EXCLUDE" then _ci = _ci + 1 end
      elseif _ca == "FILE_PERMISSIONS" or _ca == "DIRECTORY_PERMISSIONS" then
        _ci = _ci + 1
        while _ci <= #args and tostring(args[_ci]):match("^[A-Z_]+$") and args[_ci] ~= "DESTINATION" do _ci = _ci + 1 end
      else
        for _, _part in ipairs(list_of(tostring(_ca))) do srcs[#srcs+1] = _part end
        _ci = _ci + 1
      end
    end
    if dest then
      local _dest = tostring(dest)
      if _dest:sub(1,1) ~= "/" then _dest = CFAKE_BUILDDIR .. "/" .. _dest end
      mkdir_p2(_dest)
      for _, _src0 in ipairs(srcs) do
        local _src = tostring(_src0)
        local _resolved = _src
        if _src:sub(1,1) ~= "/" then
          local _cand1 = (cur_dir().src or "") .. "/" .. _src
          local _cand2 = (cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. _src
          if file_exists(_cand1) then _resolved = _cand1 elseif file_exists(_cand2) then _resolved = _cand2 end
        end
        if is_dir(_resolved) then
          local _tgt = _dest .. "/" .. basename(_resolved)
          mkdir_p2(_tgt)
          local _h = io.popen("cp -a -- '" .. _resolved:gsub("'", "'\\''") .. "/.' '" .. _tgt:gsub("'", "'\\''") .. "/' 2>/dev/null"); if _h then _h:close() end
        else
          copy_file(_resolved, _dest .. "/" .. basename(_resolved))
        end
      end
    end
  elseif sub == "COPY_FILE" then
    local _src = tostring(args[2] or "")
    local _dst = tostring(args[3] or "")
    local _only_diff = false
    for _ci = 4, #args do if args[_ci] == "ONLY_IF_DIFFERENT" then _only_diff = true end end
    if _src:sub(1,1) ~= "/" then
      local _c1 = (cur_dir().src or "") .. "/" .. _src
      local _c2 = (cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. _src
      if file_exists(_c1) then _src = _c1 elseif file_exists(_c2) then _src = _c2 end
    end
    if _dst:sub(1,1) ~= "/" then _dst = (cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. _dst end
    local _dd = dirname(_dst)
    if _dd ~= "." and _dd ~= "" then mkdir_p2(_dd) end
    if _only_diff and file_exists(_dst) then
      local _a = read_all(_src); local _b = read_all(_dst)
      if _a ~= nil and _a == _b then return end
    end
    copy_file(_src, _dst)
  elseif sub == "COPY" then
    -- file(COPY src... DESTINATION dir [FILES_MATCHING ...] [PATTERN ...]
    --      [FILE_PERMISSIONS perm...] [DIRECTORY_PERMISSIONS perm...])
    local dest = nil; local srcs = {}
    local _ci = 2
    while _ci <= #args do
      local _ca = args[_ci]
      if _ca == "DESTINATION" then dest = args[_ci+1]; _ci = _ci + 2
      elseif _ca == "FILES_MATCHING" or _ca == "USE_SOURCE_PERMISSIONS" or _ca == "NO_SOURCE_PERMISSIONS" then
        _ci = _ci + 1
      elseif _ca == "PATTERN" then
        _ci = _ci + 2
        if args[_ci] == "EXCLUDE" then _ci = _ci + 1 end
      elseif _ca == "FILE_PERMISSIONS" or _ca == "DIRECTORY_PERMISSIONS" then
        _ci = _ci + 1
        while _ci <= #args and tostring(args[_ci]):match("^[A-Z_]+$") and args[_ci] ~= "DESTINATION" and args[_ci] ~= "PATTERN" and args[_ci] ~= "FILES_MATCHING" do _ci = _ci + 1 end
      else srcs[#srcs+1] = _ca; _ci = _ci + 1 end
    end
    if dest then
      if dest:sub(1,1) ~= "/" then dest = (cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. dest end
      mkdir_p2(dest)
      for _, src0 in ipairs(srcs) do
        local src = tostring(src0)
        if src:sub(1,1) ~= "/" then
          local _cand1 = (cur_dir().src or "") .. "/" .. src
          local _cand2 = (cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. src
          if file_exists(_cand1) or is_dir(_cand1) then src = _cand1
          elseif file_exists(_cand2) or is_dir(_cand2) then src = _cand2 end
        end
        if is_dir(src) then
          local _trail = src:sub(-1) == "/"
          local _sdest = dest
          if not _trail then _sdest = dest .. "/" .. basename(src:gsub("/+$", "")) end
          mkdir_p2(_sdest)
          local _srcnz = src:gsub("/+$", "")
          local h = io.popen("cp -a -- '" .. _srcnz:gsub("'", "'\\''") .. "/.' '" .. _sdest:gsub("'", "'\\''") .. "/' 2>/dev/null"); if h then h:close() end
        else copy_file(src, dest .. "/" .. basename(src)) end
      end
    end
  elseif sub == "STRINGS" then
    local path, outvar = args[2], args[3]
    local regex = nil; local limit = nil; local minlen = 0; local maxlen = nil
    for i = 4, #args do
      if args[i] == "REGEX" then regex = args[i+1]
      elseif args[i] == "LIMIT" then limit = tonumber(args[i+1])
      elseif args[i] == "MINIMUM_LENGTH" then minlen = tonumber(args[i+1]) or 0
      elseif args[i] == "LENGTH_MINIMUM" then minlen = tonumber(args[i+1]) or 0
      elseif args[i] == "LENGTH_MAXIMUM" then maxlen = tonumber(args[i+1]) end
    end
    if path:sub(1,1) ~= "/" and not file_exists(path) then
      local cand = cur_dir().src .. "/" .. path
      if file_exists(cand) then path = cand end
    end
    -- The C strings_file call returns the length-filtered lines.
    -- Binary input splits on non-printable runs. Text input splits
    -- on line endings. The regex and limit filters stay in Lua.
    local _lines = nil
    if repl.strings_file then _lines = repl.strings_file(tostring(path), minlen, maxlen or -1) end
    if _lines == nil then
      local data = read_all(path) or ""
      local _runs = {}
      local _cur = ""
      for _i = 1, #data do
        local _b = data:byte(_i)
        if _b >= 32 and _b <= 126 then _cur = _cur .. string.char(_b)
        else
          if #_cur >= 4 then _runs[#_runs+1] = _cur end
          _cur = ""
        end
      end
      if #_cur >= 4 then _runs[#_runs+1] = _cur end
      _lines = {}
      if data:find("%z") then
        _lines = _runs
      else
        for line in (data .. "\n"):gmatch("([^\r\n]*)\r?\n") do _lines[#_lines+1] = line end
      end
    end
    local out = {}
    for _, line in ipairs(_lines) do
      if regex then
        if ere_find(line, regex) then out[#out+1] = line end
      else out[#out+1] = line end
      if limit and #out >= limit then break end
    end
    set_var(outvar, join_list(out))
  elseif sub == "RELATIVE_PATH" then
    -- file(RELATIVE_PATH outvar dir file): upstream requires absolute
    -- paths and gives an empty result when either side is not absolute
    -- or carries no root. Equal paths also give empty.
    local outvar = args[2] or ""
    local dir = tostring(args[3] or "")
    local file = tostring(args[4] or "")
    local function _parts(pth)
      local parts = {}
      for part in pth:gmatch("[^/]+") do if part ~= "." then parts[#parts+1] = part end end
      return parts
    end
    local _dabs = dir:sub(1, 1) == "/"
    local _fabs = file:sub(1, 1) == "/"
    local _result = ""
    if _dabs and _fabs then
      local bp = _parts(dir)
      local tp = _parts(file)
      local common = 0
      while common < #bp and common < #tp and bp[common+1] == tp[common+1] do common = common + 1 end
      local segs = {}
      for _k = common + 1, #bp do segs[#segs+1] = ".." end
      for _k = common + 1, #tp do segs[#segs+1] = tp[_k] end
      _result = table.concat(segs, "/")
    end
    set_var(outvar, _result)
  elseif sub == "TO_CMAKE_PATH" then
    set_var(args[2], ((args[3] or ""):gsub("\\", "/")))
  elseif sub == "TO_NATIVE_PATH" then
    set_var(args[2], args[3] or "")
  elseif sub == "GENERATE" then
    -- file(GENERATE OUTPUT out CONTENT ... | TARGET t ...)
    local outp, content, target = nil, nil, nil
    for i = 2, #args do
      if args[i] == "OUTPUT" then outp = args[i+1]
      elseif args[i] == "CONTENT" then content = args[i+1]
      elseif args[i] == "TARGET" then target = args[i+1]
      elseif args[i] == "INPUT" then content = read_all(args[i+1])
      end
    end
    if outp then
      local _opath = tostring(outp)
      if _opath:find("$<", 1, true) then _opath = expand_genex_in_string(_opath, target) end
      if content then
        -- CONTENT form evaluates genex. INPUT form is a configure_file
        -- product: copy it verbatim and expand genex only, keeping
        -- ${} pc variables intact for pkg-config.
        local _is_input = false
        for i = 2, #args do if args[i] == "INPUT" then _is_input = true end end
        if _is_input then
          if content:find("$<", 1, true) then content = expand_genex_in_string(content, target) end
        else
          content = expand_all(content, target)
        end
        write_all(_opath, content)
        gen_headers[#gen_headers+1] = _opath
      elseif content == nil then
        gen_headers[#gen_headers+1] = _opath
      end
    end
  elseif sub == "DOWNLOAD" then
    if repl_download_allowed() then
      local _url, _dst = args[2], args[3]
      local _status_ok = false
      for i = 4, #args do if args[i] == "STATUS" then _status_ok = true end end
      local _cmd = {"curl", "-fsSL", "--connect-timeout", "30", "-o", tostring(_dst), tostring(_url)}
      local _out, _rc = repl.execute(_cmd)
      -- repl.execute returns (stdout, rc, stderr); verify the file exists
      -- because a failed curl must not silently succeed.
      do local _f = io.open(tostring(_dst), "rb"); if _f then _f:close(); _rc = (_rc == 0) and 0 or _rc else _rc = 1 end end
      -- EXPECTED_HASH: verify when present (upstream fatal-errors on mismatch).
      local _exp = nil
      for i = 4, #args do if args[i] == "EXPECTED_HASH" then _exp = tostring(args[i+1] or "") end end
      if _exp and _exp ~= "" and _rc == 0 then
        local _h, _ht = _exp:match("^([A-Za-z0-9_]+)=(.*)$")
        if _h and _ht then
          local _algo = _h:upper()
          local _pf = io.popen((_algo == "SHA256" and "sha256sum" or "md5sum") .. " -- '" .. tostring(_dst):gsub("'", "'\\''") .. "' 2>/dev/null")
          local _line = _pf and _pf:read("*l") or nil; if _pf then _pf:close() end
          local _got = _line and _line:match("^(%x+)") or ""
          if _got:lower() ~= _ht:lower() then _rc = 1; _exp = nil end
        end
      end
      if _status_ok then
        -- STATUS var is the token after STATUS; find it in args
        for i = 4, #args do if args[i] == "STATUS" then set_var(args[i+1], (_rc == 0) and "0;No error" or (tostring(_rc) .. ";download failed")) end end
      elseif _rc ~= 0 then
        fatal("file(DOWNLOAD ...) failed with curl exit " .. tostring(_rc))
      end
      return
    end
    fatal("file(DOWNLOAD ...) needs network; cfake never downloads during build (set CFAKE_ALLOW_NETWORK=ON to allow networking)")
  elseif sub == "REMOVE" or sub == "REMOVE_RECURSE" then
    for i = 2, #args do local h = io.popen("rm -rf -- '" .. tostring(args[i]):gsub("'", "'\\''") .. "'"); if h then h:close() end end
  elseif sub == "RENAME" then
    local h = io.popen("mv -- '" .. args[2]:gsub("'", "'\\''") .. "' '" .. args[3]:gsub("'", "'\\''") .. "'"); if h then h:close() end
  elseif sub == "TOUCH" then
    for i = 2, #args do local f = io.open(args[i], "a"); if f then f:close() end end
  elseif sub == "SIZE" then
    local f = io.open(args[2], "rb"); if f then local n = f:seek("end"); f:close(); set_var(args[3], tostring(n or 0)) else set_var(args[3], "0") end
  elseif sub == "CONFIGURE" then
    -- file(CONFIGURE OUTPUT <file> INPUT <in> | CONTENT <text>
    --      [@ONLY] [NO_EXPAND_LIST_ELEMENTS])
    local _outp, _inp, _content = nil, nil, nil
    local _atonly, _noexpand = false, false
    local _fi = 2
    while _fi <= #args do
      local _fa = tostring(args[_fi])
      if _fa == "OUTPUT" then _outp = args[_fi+1]; _fi = _fi + 2
      elseif _fa == "INPUT" then _inp = args[_fi+1]; _fi = _fi + 2
      elseif _fa == "CONTENT" then _content = args[_fi+1]; _fi = _fi + 2
      elseif _fa == "@ONLY" then _atonly = true; _fi = _fi + 1
      elseif _fa == "NO_EXPAND_LIST_ELEMENTS" then _noexpand = true; _fi = _fi + 1
      else _fi = _fi + 1 end
    end
    if _outp then
      local _data = _content
      if _data == nil and _inp then _data = read_all(tostring(_inp)) end
      if _data ~= nil then
        local _opath = tostring(_outp)
        if _opath:sub(1, 1) ~= "/" then _opath = cur_dir().bin .. "/" .. _opath end
        local _od = dirname(_opath); if _od ~= "." then mkdir_p2(_od) end
        write_all(_opath, substitute_config(_data, _atonly))
        gen_headers[#gen_headers+1] = _opath
      end
    end
  elseif sub == "MD5" or sub == "SHA256" or sub == "SHA512" then
    set_var(args[3], "")
  else
    io.stderr:write("cfake: warning: unsupported file(" .. sub .. ")\n")
  end
  if _fkey then S._file_sub = S._file_sub or {}; local _rec = S._file_sub[_fkey]; if not _rec then _rec = {n = 0, t = 0}; S._file_sub[_fkey] = _rec end; _rec.n = _rec.n + 1; _rec.t = _rec.t + (_now() - _fsub_t0) end
end)

-- get_filename_component + cmake_path
local function get_path_component(path, mode)
  if mode == "DIRECTORY" then return dirname(path)
  elseif mode == "NAME" then return basename(path)
  elseif mode == "EXT" then local _fd = basename(path):find(".", 1, true); return _fd and basename(path):sub(_fd) or ""
  elseif mode == "LAST_EXT" then local _b = basename(path); local _li = _b:match("()%.[^.]*$"); return _li and _b:sub(_li) or ""
  elseif mode == "NAME_WLE" then local _b = basename(path); local _li = _b:match("()%.[^.]*$"); return _li and _b:sub(1, _li - 1) or _b
  elseif mode == "NAME_WE" then local _fd = basename(path):find(".", 1, true); return _fd and basename(path):sub(1, _fd - 1) or basename(path)
  elseif mode == "PATH" then return dirname(path)
  elseif mode == "ABSOLUTE" then
    if path:sub(1,1) == "/" then return path end
    return (cur_dir().src or "") .. "/" .. path
  elseif mode == "REALPATH" then
    local abs = path
    if abs:sub(1,1) ~= "/" then abs = (cur_dir().src or "") .. "/" .. abs end
    -- One C realpath(3) call resolves . .. and symlinks. The C
    -- helper also handles nonexistent tails by canonicalizing
    -- the existing prefix. Fall back to lexical join on nil.
    local _rp = S._realpath_cached(abs)
    if _rp == nil then
      local parts = {}
      for comp in abs:gmatch("[^/]+") do
        if comp == ".." then table.remove(parts)
        elseif comp ~= "." and comp ~= "" then parts[#parts+1] = comp end
      end
      _rp = "/" .. table.concat(parts, "/")
    end
    if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE realpath-result path=" .. tostring(path) .. " result=" .. _rp .. " curdir=" .. tostring(cur_dir() and cur_dir().src) .. " listdir=" .. tostring(get_var("CMAKE_CURRENT_LIST_DIR")) .. "\n") end
    return _rp
  elseif mode == "PROGRAM" then return split_first_word(path) or path
  end
  return path
end
reg("get_filename_component", function(args)
  local outvar, path, mode = args[1], args[2], args[3]
  if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE gfc out=" .. tostring(outvar) .. " path=" .. tostring(path) .. " mode=" .. tostring(mode) .. " scopes=" .. tostring(#scopes) .. " curdir=" .. tostring(cur_dir() and cur_dir().src) .. " listdir=" .. tostring(get_var("CMAKE_CURRENT_LIST_DIR")) .. "\n") end
  -- ABSOLUTE BASE_DIR x
  if mode == "ABSOLUTE" then
    local base = nil
    for i = 4, #args do if args[i] == "BASE_DIR" then base = args[i+1] end end
    local _is_abs = function(_p) return tostring(_p or ""):sub(1, 1) == "/" end
    if not _is_abs(path) then
      if base ~= nil then
        if base ~= "" then path = base .. "/" .. path end
      else
        path = cur_dir().src .. "/" .. path
      end
    end
    if _is_abs(path) then
      local _parts = {}
      for _c in path:gmatch("[^/]+") do
        if _c == ".." then table.remove(_parts)
        elseif _c ~= "." and _c ~= "" then _parts[#_parts+1] = _c end
      end
      path = "/" .. table.concat(_parts, "/")
    else
      local _parts = {}
      for _c in path:gmatch("[^/]+") do
        if _c == ".." then
          if #_parts > 0 and _parts[#_parts] ~= ".." then table.remove(_parts)
          else _parts[#_parts+1] = ".." end
        elseif _c ~= "." and _c ~= "" then _parts[#_parts+1] = _c end
      end
      path = table.concat(_parts, "/")
      if path == "" then path = "." end
    end
    set_var(outvar, path); return
  end
  set_var(outvar, get_path_component(tostring(path), tostring(mode or "NAME")))
end)
reg("cmake_path", function(args)
  local sub = tostring(args[1] or ""):upper()
  local function parse_unix_path(pth)
    -- returns rootname, rootdir, rootpath, relative_part
    local s = tostring(pth or "")
    if s:sub(1, 1) == "/" then
      return "", "/", "/", s:sub(2)
    end
    return "", "", "", s
  end
  local function normalize_path(pth)
    local s = tostring(pth or "")
    local rootname, _, rootpath, rel = parse_unix_path(s)
    local parts = {}
    for part in rel:gmatch("[^/]+") do
      if part == ".." then
        if #parts > 0 and parts[#parts] ~= ".." then table.remove(parts)
        elseif rootpath == "" then parts[#parts+1] = ".." end
      elseif part ~= "." then
        parts[#parts+1] = part
      end
    end
    local joined = table.concat(parts, "/")
    if rootpath ~= "" then
      if joined == "" then return rootpath end
      return rootpath .. joined
    end
    if joined == "" then return "." end
    return joined
  end
  local function file_stem(fn, last_only)
    if fn == "." or fn == ".." then return fn end
    if fn:sub(1, 1) == "." and fn:find(".", 2, true) == nil then return fn end
    if last_only then
      local d = fn:match("^(.*)%.[^./]*$")
      return d or fn
    end
    local d = fn:find(".", 1, true)
    if d then return fn:sub(1, d - 1) end
    return fn
  end
  local function file_ext(fn, last_only)
    if fn == "." or fn == ".." then return "" end
    if fn == ".file" or (fn:sub(1,1) == "." and fn:find(".", 2, true) == nil) then return "" end
    if last_only then
      return fn:match("(%.[^./]*)$") or ""
    end
    local d = (fn:sub(1,1) == ".") and fn:find(".", 2, true) or fn:find(".", 1, true)
    if d then return fn:sub(d) end
    return ""
  end
  local function cp_error(msg)
    local _cn = S._cur_node
    local _loc = _cn and (basename(tostring(_cn.file)) .. ":" .. tostring(_cn.line)) or "unknown:0"
    io.stderr:write("CMake Error at " .. _loc .. " (cmake_path):\n  " .. msg .. "\n\n")
    S.send_error = true
  end
  if sub == "GET" then
    local var, mode = args[2], tostring(args[3] or ""):upper()
    if get_var(var) == nil then
      cp_error("cmake_path undefined variable for input path.")
      set_var(args[#args], "")
      return
    end
    local last_only = false
    local outvar = args[#args]
    for i = 4, #args - 1 do if tostring(args[i]):upper() == "LAST_ONLY" then last_only = true end end
    local pth = get_var(var) or ""
    local _, rootdir, rootpath, relpart = parse_unix_path(pth)
    local result = ""
    if mode == "ROOT_NAME" then result = ""
    elseif mode == "ROOT_DIRECTORY" then result = rootdir
    elseif mode == "ROOT_PATH" then result = rootpath
    elseif mode == "RELATIVE_PART" then result = relpart
    elseif mode == "FILENAME" then
      local trimmed = tostring(pth):gsub("/+$", "")
      if trimmed == "" then result = "" else result = basename(trimmed) end
      if tostring(pth) == "/" then result = "" end
    elseif mode == "PARENT_PATH" then
      local trimmed = tostring(pth):gsub("/+$", "")
      if trimmed == "" then result = rootpath
      else
        local parent = dirname(trimmed)
        result = parent
      end
      if tostring(pth) == "/" then result = "/" end
    elseif mode == "EXTENSION" then
      local trimmed = tostring(pth):gsub("/+$", "")
      result = file_ext(basename(trimmed), last_only)
    elseif mode == "STEM" then
      local trimmed = tostring(pth):gsub("/+$", "")
      result = file_stem(basename(trimmed), last_only)
    else
      result = ""
    end
    set_var(outvar, result)
  elseif sub == "APPEND" then
    local var = args[2]
    local outvar = nil
    local elems = {}
    local i = 3
    while i <= #args do
      if args[i] == "OUTPUT_VARIABLE" then outvar = args[i+1]; i = i + 1
      else elems[#elems+1] = args[i] end
      i = i + 1
    end
    local cur = get_var(var) or ""
    local result = cur
    for _, e in ipairs(elems) do
      local es = tostring(e)
      if es == "" then
        if result ~= "/" and result:sub(-1) ~= "/" then result = result .. "/" end
        if result == "" then result = "/" end
      elseif es:sub(1, 1) == "/" then
        result = es
      else
        if result == "" then result = es
        elseif result:sub(-1) == "/" then result = result .. es
        else result = result .. "/" .. es end
      end
    end
    if outvar then set_var(outvar, result) else set_var(var, result) end
  elseif sub == "APPEND_STRING" then
    local var = args[2]; local outvar = nil; local elems = {}
    local i = 3
    while i <= #args do
      if args[i] == "OUTPUT_VARIABLE" then outvar = args[i+1]; i = i + 1 else elems[#elems+1] = args[i] end
      i = i + 1
    end
    local result = get_var(var) or ""
    for _, e in ipairs(elems) do result = result .. tostring(e) end
    if outvar then set_var(outvar, result) else set_var(var, result) end
  elseif sub == "ABSOLUTE_PATH" then
    local var = args[2]; local outvar = nil; local base = nil
    local i = 3
    while i <= #args do
      if args[i] == "OUTPUT_VARIABLE" then outvar = args[i+1]; i = i + 1
      elseif args[i] == "BASE_DIRECTORY" then base = args[i+1]; i = i + 1 end
      i = i + 1
    end
    local pth = get_var(var) or ""
    local result
    if pth:sub(1, 1) == "/" then result = normalize_path(pth)
    else result = normalize_path((base or cur_dir().src) .. "/" .. pth) end
    if outvar then set_var(outvar, result) else set_var(var, result) end
  elseif sub == "RELATIVE_PATH" then
    local var = args[2]; local outvar = nil; local base = nil; local topath = nil
    local i = 3
    while i <= #args do
      if args[i] == "OUTPUT_VARIABLE" then outvar = args[i+1]; i = i + 1
      elseif args[i] == "BASE_DIRECTORY" then base = args[i+1]; i = i + 1
      elseif args[i] == "PATH" then topath = args[i+1]; i = i + 1 end
      i = i + 1
    end
    -- Fallback (CMake 3.20+ forms differ); relative path via common prefix.
    local function parts_of(pth)
      local parts = {}
      for part in tostring(pth):gmatch("[^/]+") do if part ~= "." then parts[#parts+1] = part end end
      return parts
    end
    local bp = parts_of(normalize_path(base or ""))
    local tp = parts_of(normalize_path(toppath or get_var(var) or ""))
    local common = 0
    while common < #bp and common < #tp and bp[common+1] == tp[common+1] do common = common + 1 end
    local segs = {}
    for _k = common + 1, #bp do segs[#segs+1] = ".." end
    for _k = common + 1, #tp do segs[#segs+1] = tp[_k] end
    local result = table.concat(segs, "/")
    if outvar then set_var(outvar, result) else set_var(var, result) end
  elseif sub == "NORMALIZE" or sub == "NORMAL_PATH" then
    local var = args[2]
    set_var(var, normalize_path(get_var(var) or ""))
  elseif sub == "REMOVE_FILENAME" then
    local var = args[2]; set_var(var, dirname(get_var(var) or ""))
  elseif sub == "REPLACE_FILENAME" then
    local var = args[2]; set_var(var, dirname(get_var(var) or "") .. "/" .. tostring(args[3] or ""))
  elseif sub == "REPLACE_EXTENSION" then
    local var = args[2]
    local newext = tostring(args[3] or "")
    local pth = get_var(var) or ""
    local trimmed = pth:gsub("/+$", "")
    local dir = dirname(trimmed)
    local fn = basename(trimmed)
    local stem = file_stem(fn, false)
    local joined
    if dir == "." or dir == "" then joined = stem .. newext
    elseif dir == "/" then joined = "/" .. stem .. newext
    else joined = dir .. "/" .. stem .. newext end
    set_var(var, joined)
  elseif sub == "SET" then
    -- cmake_path(SET <var> [NORMALIZE] <input>)
    local _sv = args[2]
    local _sval = ""
    if tostring(args[3] or ""):upper() == "NORMALIZE" then
      _sval = normalize_path(args[4] or "")
    else
      _sval = tostring(args[3] or "")
    end
    set_var(_sv, _sval)
  elseif sub == "CONVERT" then
    local input = tostring(args[2] or "")
    local mode = tostring(args[3] or ""):upper()
    local outvar = args[4]
    local normalize_flag = false
    for i = 5, #args do if args[i] == "NORMALIZE" then normalize_flag = true end end
    local result
    if mode == "TO_CMAKE_PATH_LIST" then
      -- Unix: also handle ':' separated input lists in TO_CMAKE form
      local parts = {}
      for part in (input .. ";"):gmatch("(.-);") do parts[#parts+1] = part end
      if #parts == 1 and input:find(":", 1, true) and input:sub(1, 1) == "/" then
        parts = {}
        for part in (input .. ":"):gmatch("(.-):") do parts[#parts+1] = part end
      end
      local outp = {}
      for _, part in ipairs(parts) do
        local pp = part
        if normalize_flag then pp = normalize_path(pp) end
        outp[#outp+1] = pp
      end
      result = table.concat(outp, ";")
    elseif mode == "TO_CMAKE_PATH" then
      result = normalize_flag and normalize_path(input) or input
    elseif mode == "TO_NATIVE_PATH_LIST" then
      local parts = {}
      for part in (input .. ";"):gmatch("(.-);") do parts[#parts+1] = part end
      local outp = {}
      for _, part in ipairs(parts) do
        local pp = normalize_flag and normalize_path(part) or part
        outp[#outp+1] = pp
      end
      -- Unix native list separator is ':'
      result = table.concat(outp, ":")
      if #parts == 1 then result = outp[1] end
    elseif mode == "TO_NATIVE_PATH" then
      result = normalize_flag and normalize_path(input) or input
    else
      result = input
    end
    if outvar then set_var(outvar, result) end
  elseif sub == "IS_PREFIX" then
    -- cmake_path(IS_PREFIX <path-var> <input> [NORMALIZE] <outvar>):
    -- the first argument is a variable name holding the prefix; <input>
    -- is a path value (possibly a variable name, already expanded by
    -- the dispatcher). Trailing separators normalize away.
    local _pre = get_var(tostring(args[2] or ""))
    if _pre == nil then _pre = tostring(args[2] or "") end
    _pre = tostring(_pre)
    local _pth = tostring(args[3] or "")
    local _outvar = args[4]
    if args[4] == "NORMALIZE" then _outvar = args[5] end
    local _hit = false
    if repl.path_is_prefix then
      _hit = repl.path_is_prefix(_pre, _pth)
    else
      _pre = normalize_path(_pre)
      _pth = normalize_path(_pth)
      if _pth == _pre then _hit = true
      elseif _pre == "/" then _hit = _pth:sub(1, 1) == "/"
      elseif _pre == "." then _hit = _pth:sub(1, 1) ~= "/"
      else _hit = _pth:sub(1, #_pre + 1) == _pre .. "/" end
    end
    if _outvar then set_var(_outvar, _hit and "TRUE" or "FALSE") end
  elseif sub == "COMPARE" then
    local a = tostring(args[2] or "")
    local op = tostring(args[3] or ""):upper()
    local b = tostring(args[4] or "")
    local outvar = args[5]
    local na = normalize_path(a); local nb = normalize_path(b)
    local r = false
    if op == "EQUAL" then r = (na == nb) elseif op == "NOT_EQUAL" then r = (na ~= nb) end
    if outvar then set_var(outvar, r and "TRUE" or "FALSE") end
  end
end)
function split_first_word(s) return tostring(s):match("^%s*(%S+)") end
function split_words(s)
  local out = {}
  for w in tostring(s or ""):gmatch("%S+") do out[#out+1] = w end
  return out
end
S.split_words = split_words

-- mark_as_advanced: accept
reg("mark_as_advanced", function(args) end)
reg("set_tests_properties", function(args) end)
reg("set_property", function(args)
  -- set_property(TARGET t PROPERTY k v) / GLOBAL / DIRECTORY / SOURCE ...
  local scope = tostring(args[1] or ""):upper()
  if scope == "TARGET" then
    local t = targets[resolve_target(args[2])]
    if t then
      do
        local _pc = 0
        for _pi = 3, #args do if args[_pi] == "PROPERTY" then _pc = _pc + 1 end end
        if _pc > 1 then
          local _k = nil; local _vals = {}; local _ap = false; local _aps = false; local _pi = 3
          while _pi <= #args do
            local _a = args[_pi]
            if _a == "PROPERTY" then
              _k = args[_pi + 1]; _pi = _pi + 2
            elseif _a == "APPEND_STRING" then _ap = true; _aps = true; _pi = _pi + 1
            elseif _a == "APPEND" then _ap = true; _aps = false; _pi = _pi + 1
            else
              if _k ~= nil then _vals[#_vals + 1] = _a end
              _pi = _pi + 1
            end
          end
          local _na = {"TARGET", args[2]}
          if _aps then _na[#_na + 1] = "APPEND_STRING" elseif _ap then _na[#_na + 1] = "APPEND" end
          if _k ~= nil then
            _na[#_na + 1] = "PROPERTY"; _na[#_na + 1] = _k
            for _, _v in ipairs(_vals) do _na[#_na + 1] = _v end
          end
          args = _na
        end
      end
      local append = false
      local append_string = false
      local i = 3
      while i <= #args do
        if args[i] == "APPEND_STRING" then append = true; append_string = true; i = i + 1
        elseif args[i] == "APPEND" then append = true; append_string = false; i = i + 1
        elseif args[i] == "PROPERTY" then
          local k = tostring(args[i+1])
          local vals = {}
          local j = i + 2
          while j <= #args and args[j] ~= "PROPERTY" and args[j] ~= "APPEND" and args[j] ~= "APPEND_STRING" do vals[#vals+1] = tostring(args[j]); j = j + 1 end
          if append and (t.props[k] == nil or t.props[k] == "") then
            local _seed = nil
            if k == "INTERFACE_COMPILE_DEFINITIONS" then _seed = t.defs_pub
            elseif k == "COMPILE_DEFINITIONS" then _seed = t.defs_priv
            elseif k == "INTERFACE_COMPILE_OPTIONS" then _seed = t.opts_pub
            elseif k == "COMPILE_OPTIONS" or k == "COMPILE_FLAGS" then _seed = t.opts_priv
            elseif k == "INTERFACE_INCLUDE_DIRECTORIES" then _seed = t.includes_pub
            elseif k == "INCLUDE_DIRECTORIES" then _seed = t.includes_priv
            elseif k == "INTERFACE_LINK_LIBRARIES" then _seed = t.link_libs_pub or t.link_libs
            elseif k == "LINK_LIBRARIES" then _seed = t.link_libs
            elseif k == "INTERFACE_LINK_OPTIONS" then _seed = t.linkopts_pub
            elseif k == "LINK_OPTIONS" or k == "LINK_FLAGS" then _seed = t.linkopts
            end
            if _seed and #_seed > 0 then t.props[k] = table.concat(_seed, ";") end
          end
          local joined = table.concat(vals, ";")
          if not append and not append_string and #vals == 0 then t.props[k] = nil
          elseif append and append_string and t.props[k] ~= nil and t.props[k] ~= "" then t.props[k] = S._rope_append_node(t.props[k], {joined})
          elseif append and t.props[k] ~= nil and t.props[k] ~= "" then t.props[k] = S._rope_append_node(t.props[k], {";", joined})
          else t.props[k] = joined end
          if (k == "COMPILE_OPTIONS" or k == "COMPILE_FLAGS" or k == "INTERFACE_COMPILE_OPTIONS" or k == "LINK_FLAGS" or k == "LINK_OPTIONS" or k == "INTERFACE_COMPILE_DEFINITIONS" or k == "COMPILE_DEFINITIONS") and S._is_rope(t.props[k]) then t.props[k] = S._rope_flat(t.props[k]) end
          if k == "COMPILE_OPTIONS" or k == "COMPILE_FLAGS" then
            t.opts_priv = {}
            for _part in t.props[k]:gmatch("[^; \t]+") do t.opts_priv[#t.opts_priv+1] = _part end
          elseif k == "INTERFACE_COMPILE_OPTIONS" then
            t.opts_pub = {}
            for _, part in ipairs(list_of(t.props[k])) do t.opts_pub[#t.opts_pub+1] = part end
          elseif k == "LINK_FLAGS" or k == "LINK_OPTIONS" then
            t.linkopts = {}
            for _part in t.props[k]:gmatch("[^; \t]+") do t.linkopts[#t.linkopts+1] = _part end
          elseif k == "INTERFACE_LINK_OPTIONS" then
            t.linkopts_pub = t.linkopts_pub or {}
            t.linkopts_pub = {}
            for _part in t.props[k]:gmatch("[^; \t]+") do t.linkopts_pub[#t.linkopts_pub+1] = _part end
          elseif k == "INTERFACE_COMPILE_DEFINITIONS" then
            t.defs_pub = {}
            for _, part in ipairs(list_of(t.props[k])) do t.defs_pub[#t.defs_pub+1] = part end
          elseif k == "COMPILE_DEFINITIONS" then
            t.defs_priv = {}
            for _, part in ipairs(split_top(t.props[k], ";")) do if not tostring(part):find("$<", 1, true) then t.defs_priv[#t.defs_priv+1] = part end end
          elseif k == "INCLUDE_DIRECTORIES" then
            t.includes_priv = {}
            for _, part in ipairs(list_of(t.props[k])) do t.includes_priv[#t.includes_priv+1] = part end
          elseif k == "INTERFACE_INCLUDE_DIRECTORIES" then
            t.includes_pub = {}
            for _, part in ipairs(list_of(t.props[k])) do t.includes_pub[#t.includes_pub+1] = part end
          elseif k == "INTERFACE_LINK_LIBRARIES" or k == "LINK_LIBRARIES" then
            local _lv = list_of(t.props[k])
            if k == "INTERFACE_LINK_LIBRARIES" then
              t.link_libs_pub = {}
              t.link_libs = {}
              for _, part in ipairs(_lv) do t.link_libs[#t.link_libs+1] = part; t.link_libs_pub[#t.link_libs_pub+1] = part end
            else
              t.link_libs = {}
              for _, part in ipairs(_lv) do t.link_libs[#t.link_libs+1] = part end
            end
          end
          append = false; append_string = false
          i = j
        else i = i + 1 end
      end
    end
  elseif scope == "GLOBAL" then
    S.global_props = S.global_props or {}
    local append = false; local append_string = false; local i = 2
    while i <= #args do
      if args[i] == "APPEND_STRING" then append = true; append_string = true; i = i + 1
      elseif args[i] == "APPEND" then append = true; append_string = false; i = i + 1
      elseif args[i] == "PROPERTY" then
        local k = tostring(args[i+1] or ""); local vals = {}; local j = i + 2
        while j <= #args and args[j] ~= "PROPERTY" and args[j] ~= "APPEND" and args[j] ~= "APPEND_STRING" do vals[#vals+1] = tostring(args[j]); j = j + 1 end
        local joined = table.concat(vals, ";")
        if append and append_string and S.global_props[k] ~= nil and S.global_props[k] ~= "" then S.global_props[k] = S._rope_append_node(S.global_props[k], {joined})
        elseif append and S.global_props[k] ~= nil and S.global_props[k] ~= "" then S.global_props[k] = S._rope_append_node(S.global_props[k], {";", joined})
        else S.global_props[k] = joined end
        append = false; append_string = false; i = j
      else i = i + 1 end
    end
  elseif scope == "DIRECTORY" then
    local d = cur_dir()
    if d then
      d.dir_props = d.dir_props or {}
      local append = false; local append_string = false; local i = 2
      -- args[2] may be current source dir path or omitted (current dir)
      while i <= #args do
        if args[i] == "APPEND_STRING" then append = true; append_string = true; i = i + 1
        elseif args[i] == "APPEND" then append = true; append_string = false; i = i + 1
        elseif args[i] == "PROPERTY" then
          local k = tostring(args[i+1] or ""); local vals = {}; local j = i + 2
          while j <= #args and args[j] ~= "PROPERTY" and args[j] ~= "APPEND" and args[j] ~= "APPEND_STRING" do vals[#vals+1] = tostring(args[j]); j = j + 1 end
          local joined = table.concat(vals, ";")
          if append and append_string and d.dir_props[k] ~= nil and d.dir_props[k] ~= "" then d.dir_props[k] = S._rope_append_node(d.dir_props[k], {joined})
          elseif append and d.dir_props[k] ~= nil and d.dir_props[k] ~= "" then d.dir_props[k] = S._rope_append_node(d.dir_props[k], {";", joined})
          else d.dir_props[k] = joined end
          append = false; append_string = false; i = j
        else i = i + 1 end
      end
    end
  elseif scope == "CACHE" then
    local varname = tostring(args[2] or "")
    local i = 3
    while i <= #args do
      if args[i] == "PROPERTY" then
        local k = tostring(args[i+1] or "")
        local vals = {}; local j = i + 2
        while j <= #args and args[j] ~= "PROPERTY" do vals[#vals+1] = tostring(args[j]); j = j + 1 end
        if k == "STRINGS" and varname ~= "" then
          local flat = {}
          for _, v in ipairs(vals) do for _, part in ipairs(list_of(v)) do flat[#flat+1] = part end end
          cache_note_strings(varname, flat, true)
        elseif k == "VALUE" and varname ~= "" then
          local oldv = cache_vars[varname]
          local joined = table.concat(vals, ";")
          cache_vars[varname] = joined
          if oldv ~= nil then
            for _si = 1, #scopes do
              if _scope_has_own(scopes[_si], varname) and scopes[_si][varname] == oldv then
                _scope_set(scopes[_si], varname, joined)
              end
            end
          end
        elseif k == "TYPE" and varname ~= "" then
          local cm = cache_meta[varname] or {}
          cm.type = table.concat(vals, ";")
          cache_meta[varname] = cm
        elseif k == "HELPSTRING" and varname ~= "" then
          local cm = cache_meta[varname] or {}
          cm.doc = table.concat(vals, ";")
          cache_meta[varname] = cm
        end
        i = j
      else i = i + 1 end
    end
  elseif scope == "SOURCE" then
    -- set_property(SOURCE <files>... [APPEND|APPEND_STRING] PROPERTY <name> <value>...)
    S.source_props = S.source_props or {}
    local srcs, i = {}, 2
    local append, append_string = false, false
    while i <= #args do
      local a = tostring(args[i])
      if a == "PROPERTY" then break
      elseif a == "APPEND" then append = true; i = i + 1
      elseif a == "APPEND_STRING" then append_string = true; i = i + 1
      elseif a == "DIRECTORY" then i = i + 2
      else srcs[#srcs+1] = a; i = i + 1 end
    end
    if args[i] == "PROPERTY" then
      local pname = tostring(args[i+1] or "")
      local vals = {}
      for j = i + 2, #args do vals[#vals+1] = tostring(args[j]) end
      local val = #vals == 1 and vals[1] or table.concat(vals, ";")
      for _, srcname in ipairs(srcs) do
        local src = S._source_prop_key(srcname)
        S.source_props[src] = S.source_props[src] or {}
        if append_string and S.source_props[src][pname] ~= nil then
          S.source_props[src][pname] = tostring(S.source_props[src][pname]) .. val
        elseif append and S.source_props[src][pname] ~= nil then
          S.source_props[src][pname] = tostring(S.source_props[src][pname]) .. ";" .. val
        else
          S.source_props[src][pname] = val
        end
      end
    end
  end
end)
S._source_prop_key = function(p)
  local s = tostring(p or "")
  if s == "" then return s end
  if s:sub(1, 1) == "/" then return S._norm_abs and S._norm_abs(s) or s end
  local cd = cur_dir()
  local sfull = (cd and cd.src and cd.src ~= "") and (cd.src .. "/" .. s) or nil
  local bfull = (cd and cd.bin and cd.bin ~= "") and (cd.bin .. "/" .. s) or nil
  local chosen = nil
  if sfull and file_exists(sfull) then chosen = sfull
  elseif bfull then chosen = bfull
  elseif sfull then chosen = sfull
  else chosen = s end
  return S._norm_abs and S._norm_abs(chosen) or chosen
end
S._std_target_prop = function(t, prop)
  if prop == "BINARY_DIR" then return t.dir_bin or "" end
  if prop == "SOURCE_DIR" then return t.dir_src or "" end
  if prop == "NAME" then return t.name or "" end
  if prop == "TYPE" then
    local tt = t.type
    if tt == "EXECUTABLE" then return "EXECUTABLE"
    elseif tt == "STATIC" then return "STATIC_LIBRARY"
    elseif tt == "SHARED" then return "SHARED_LIBRARY"
    elseif tt == "MODULE" then return "MODULE_LIBRARY"
    elseif tt == "INTERFACE" then return "INTERFACE_LIBRARY"
    elseif tt == "OBJECT" then return "OBJECT_LIBRARY"
    else return "UNKNOWN_LIBRARY" end
  end
  if prop == "IMPORTED" then return t.imported and "TRUE" or "FALSE" end
  if prop == "LINK_LIBRARIES" then return table.concat(t.link_libs or {}, ";") end
  if prop == "SOURCES" then
    local parts = {}
    for _, x in ipairs(t.sources or {}) do
      local _sx = tostring(x)
      if _sx:sub(1,1) ~= "/" then _sx = t.dir_src .. "/" .. _sx end
      parts[#parts+1] = _sx
    end
    return table.concat(parts, ";")
  end
  if prop == "AUTOMOC_PATH_PREFIX" then
    if t.props.AUTOMOC_PATH_PREFIX ~= nil then local _av = t.props.AUTOMOC_PATH_PREFIX; if S._is_rope(_av) then _av = S._rope_flat(_av) end; return _av end
    return "OFF"
  end
  return nil
end
reg("get_property", function(args)
  -- get_property(out TARGET t PROPERTY k) / GLOBAL ...
  local outvar = args[1]
  local scope = tostring(args[2] or ""):upper()
  if scope == "TARGET" then
    local t = targets[resolve_target(args[3])]
    local prop = nil
    local _want_set = false
    for i = 4, #args do
      if args[i] == "PROPERTY" then prop = args[i+1]
      elseif args[i] == "SET" then _want_set = true end
    end
    if _want_set then
      local _defined = false
      if t and prop then
        if t.props[prop] ~= nil then _defined = true
        elseif S._std_target_prop(t, prop) ~= nil then _defined = true end
      end
      set_var(outvar, _defined and "1" or "0")
    elseif t and prop then
      local _sv = t.props[prop]
      if S._is_rope(_sv) then _sv = S._rope_flat(_sv) end
      if _sv == nil then _sv = S._std_target_prop(t, prop) end
      if _sv == nil and (prop == "LOCATION" or prop:match("^LOCATION_")) then
        local _cl = compute_target_location(t, (prop == "LOCATION") and (get_var("CMAKE_BUILD_TYPE") or "") or prop:sub(10))
        if _cl ~= "" then _sv = _cl end
      end
      if _sv == nil then _scope_set(cur_scope(), tostring(outvar), _UNDEF)
      else set_var(outvar, _sv) end
    else
      _scope_set(cur_scope(), tostring(outvar), _UNDEF)
    end
  elseif scope == "DIRECTORY" then
    local prop = nil
    for i = 3, #args do if args[i] == "PROPERTY" then prop = args[i+1] end end
    local _d = cur_dir()
    local _pset = false
    for i = 3, #args do if args[i] == "SET" then _pset = true end end
    if _pset then set_var(outvar, (_d and _d.dir_props and prop and _d.dir_props[prop] ~= nil) and "TRUE" or "FALSE")
    else local _dv = (_d and _d.dir_props and prop and _d.dir_props[prop]) or ""; if S._is_rope(_dv) then _dv = S._rope_flat(_dv) end; set_var(outvar, _dv) end
  elseif scope == "GLOBAL" then
    local prop = nil
    for i = 3, #args do if args[i] == "PROPERTY" then prop = args[i+1] end end
    -- optional SET fallback: get_property(out GLOBAL PROPERTY k SET) -> TRUE if defined
    local _formatted = nil
    for i = 3, #args do if args[i] == "SET" then _formatted = "SET" end end
    if _formatted == "SET" then
      set_var(outvar, (S.global_props and prop and S.global_props[prop] ~= nil) and "TRUE" or "FALSE")
    elseif S.global_props and prop and S.global_props[prop] ~= nil then
      local _gv2 = S.global_props[prop]; if S._is_rope(_gv2) then _gv2 = S._rope_flat(_gv2) end; set_var(outvar, _gv2)
    else
      -- Unset property leaves the output variable undefined
      -- (upstream). An empty value would make DEFINED true
      -- and dynamic property names expand with an empty part.
      _scope_set(cur_scope(), tostring(outvar), _UNDEF)
    end
  elseif scope == "SOURCE" then
    local prop = nil
    local _src = args[3]
    local _want_set = false
    for i = 4, #args do
      if args[i] == "PROPERTY" then prop = args[i+1]
      elseif args[i] == "SET" then _want_set = true end
    end
    local _sp = S.source_props or {}
    local _v = nil
    local _srcs = tostring(_src or "")
    local _cands = {S._source_prop_key(_src)}
    for _, _c in ipairs(_cands) do if _sp[_c] and prop and _sp[_c][prop] ~= nil then _v = _sp[_c][prop]; break end end
    if _want_set then
      set_var(outvar, (_v ~= nil and _v ~= "") and "TRUE" or "FALSE")
    elseif _v == nil then
      _scope_set(cur_scope(), tostring(outvar), _UNDEF)
    else
      set_var(outvar, _v)
    end
  else set_var(outvar, "") end
end)

reg("get_cmake_property", function(args)
  -- get_cmake_property(<outvar> <name>): read a GLOBAL property.
  -- Upstream also answers VARIABLES, CACHE_VARIABLES and similar
  -- meta queries; answer the global-property form plus VARIABLES.
  local outvar, name = args[1], args[2]
  if not outvar then return end
  if tostring(name) == "VARIABLES" then
    local _names = {}
    local _seen = {}
    local function _addtab(tab)
      if type(tab) ~= "table" then return end
      for k in pairs(tab) do if k ~= "_own" and k ~= "_fn" and not _seen[tostring(k)] then _seen[tostring(k)] = true; _names[#_names+1] = tostring(k) end end
    end
    for _, _sc in ipairs(scopes) do _addtab(_sc) end
    _addtab(cache_vars)
    table.sort(_names)
    set_var(outvar, join_list(_names))
    return
  end
  if tostring(name) == "CACHE_VARIABLES" then
    local _names = {}
    for k in pairs(cache_vars or {}) do _names[#_names+1] = tostring(k) end
    table.sort(_names)
    set_var(outvar, join_list(_names))
    return
  end
  local _gpv = (S.global_props and name and S.global_props[tostring(name)]) or ""; if S._is_rope(_gpv) then _gpv = S._rope_flat(_gpv) end; set_var(outvar, _gpv)
end)
reg("get_directory_property", function(args)
  -- get_directory_property(<outvar> [directory] PROPERTY <name> [SET])
  local outvar = args[1]
  local prop = nil; local is_set = false
  for i = 2, #args do if args[i] == "PROPERTY" then prop = args[i+1] elseif args[i] == "SET" then is_set = true end end
  if prop == nil then prop = args[#args]; if prop == "SET" then prop = args[#args-1] end end
  local d = cur_dir()
  if prop == "INCLUDE_DIRECTORIES" and not is_set then
    set_var(outvar, join_list(d and d.includes or {})); return
  end
  if is_set then set_var(outvar, (d and d.dir_props and prop and d.dir_props[prop] ~= nil) and "TRUE" or "FALSE")
  else local _ddv = (d and d.dir_props and prop and d.dir_props[prop]) or ""; if S._is_rope(_ddv) then _ddv = S._rope_flat(_ddv) end; set_var(outvar, _ddv) end
end)
reg("set_directory_properties", function(args)
  -- set_directory_properties(PROPERTIES k v k2 v2 ...)
  local d = cur_dir(); if not d then return end
  d.dir_props = d.dir_props or {}
  local i = 1
  if args[1] and tostring(args[1]):upper() == "PROPERTIES" then i = 2 end
  while i + 1 <= #args do
    d.dir_props[tostring(args[i])] = tostring(args[i+1]); i = i + 2
  end
end)

local target_filename_fwd = nil
compute_target_location = function(t, cfg)
  if t.imported then
    local loc = t.props["IMPORTED_LOCATION_" .. tostring(cfg or "")] or t.props.IMPORTED_LOCATION or ""
    if loc == "" then
      for _k, _v in pairs(t.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then loc = _v; break end end
    end
    if loc == "" then
      -- Imported INTERFACE target described by link flags only (-lz):
      -- its LOCATION is that flag. LLVM's llvm-config asks for LOCATION
      -- on ZLIB::ZLIB to build --system-libs.
      local _ill = t.props.INTERFACE_LINK_LIBRARIES or ""
      if S._is_rope(_ill) then _ill = S._rope_flat(_ill) end
      local _items = {}
      for _x in tostring(_ill):gmatch("[^;]+") do _items[#_items+1] = _x end
      if #_items == 1 and _items[1]:sub(1,2) == "-l" then loc = _items[1] end
    end
    return loc
  end
  if target_filename_fwd then return t.dir_bin .. "/" .. target_filename_fwd(t) end
  return t.dir_bin .. "/" .. tostring(t.props.OUTPUT_NAME or t.name)
end
reg("get_target_property", function(args)
  local outvar, tname, prop = args[1], args[2], args[3]
  local t = targets[resolve_target(tname)]
  if not t and tname then
    local _ct = cur_dir() and cur_dir().src
    if _ct then
      for _k, _st in pairs(scoped_targets) do
        local _sd, _sn = _k:match("^(.*)|([^|]+)$")
        if _sn == tname and _sd == _ct then t = _st; break end
      end
    end
  end
  if os.getenv("CFAKE_TRACE_TARGETS") and (prop == "TYPE" or prop == "MODULE_PLUGIN_TYPES") then io.stderr:write("TRACE gtp t=[" .. tostring(tname) .. "] prop=" .. tostring(prop) .. " found=" .. tostring(t ~= nil) .. " type=" .. tostring(t and t.type) .. " mpt=" .. tostring(t and t.props and t.props.MODULE_PLUGIN_TYPES) .. " known=[" .. tostring(get_var("QT_REPO_KNOWN_MODULES")) .. "] cur=" .. tostring((cur_dir() and cur_dir().src)) .. "\n") end
  if not t then set_var(outvar, ""); return end
  if prop == "LOCATION" then
    set_var(outvar, compute_target_location(t, get_var("CMAKE_BUILD_TYPE") or ""))
  elseif prop and prop:match("^LOCATION_") then
    set_var(outvar, compute_target_location(t, prop:sub(10)))
  elseif prop == "INCLUDE_DIRECTORIES" then
    set_var(outvar, join_list(t.includes_priv or {}))
  elseif prop == "INTERFACE_INCLUDE_DIRECTORIES" then
    set_var(outvar, join_list(t.includes_pub or {}))
  elseif prop == "INTERFACE_COMPILE_DEFINITIONS" then
    set_var(outvar, join_list(t.defs_pub or {}))
  elseif prop == "COMPILE_DEFINITIONS" then
    set_var(outvar, join_list(t.defs_priv or {}))
  elseif prop == "INTERFACE_COMPILE_OPTIONS" then
    set_var(outvar, join_list(t.opts_pub or {}))
  elseif prop == "COMPILE_OPTIONS" then
    set_var(outvar, join_list(t.opts_priv or {}))
  elseif prop == "LINK_LIBRARIES" then
    set_var(outvar, join_list(t.link_libs or {}))
  elseif prop == "SOURCES" then
    local parts = {}
    local _nh = 0
    for _, x in ipairs(t.sources or {}) do
      local _sx = tostring(x)
      if _sx:sub(1,1) ~= "/" then _sx = t.dir_src .. "/" .. _sx end
      if _sx:match("%.h$") then _nh = _nh + 1 end
      parts[#parts+1] = _sx
    end
    set_var(outvar, join_list(parts))
  elseif prop == "SOURCE_DIR" then
    set_var(outvar, t.dir_src or "")
  elseif prop == "BINARY_DIR" then
    set_var(outvar, t.dir_bin or "")
  elseif prop == "INTERFACE_LINK_LIBRARIES" then
    local _pv2 = t.props.INTERFACE_LINK_LIBRARIES
    if _pv2 ~= nil and _pv2 ~= "" then
      if S._is_rope(_pv2) then _pv2 = S._rope_flat(_pv2) end
      set_var(outvar, _pv2)
    else
      local _parts = {}
      local _src = (t.link_libs_pub and #t.link_libs_pub > 0) and t.link_libs_pub or (t.link_libs or {})
      for _, _x in ipairs(_src) do _parts[#_parts+1] = tostring(_x) end
      set_var(outvar, join_list(_parts))
    end
  elseif prop == "TYPE" then
    local tt = t.type
    if tt == "EXECUTABLE" then set_var(outvar, "EXECUTABLE")
    elseif tt == "STATIC" then set_var(outvar, "STATIC_LIBRARY")
    elseif tt == "SHARED" then set_var(outvar, "SHARED_LIBRARY")
    elseif tt == "MODULE" then set_var(outvar, "MODULE_LIBRARY")
    elseif tt == "INTERFACE" then set_var(outvar, "INTERFACE_LIBRARY")
    elseif tt == "OBJECT" then set_var(outvar, "OBJECT_LIBRARY")
    else set_var(outvar, "UNKNOWN_LIBRARY") end
  elseif prop == "IMPORTED" then
    set_var(outvar, t.imported and "TRUE" or "FALSE")
  elseif prop == "NAME" then
    set_var(outvar, t.name or "")
  elseif prop == "AUTOMOC_PATH_PREFIX" then
    if t.props.AUTOMOC_PATH_PREFIX ~= nil then local _av2 = t.props.AUTOMOC_PATH_PREFIX; if S._is_rope(_av2) then _av2 = S._rope_flat(_av2) end; set_var(outvar, _av2)
    else set_var(outvar, "OFF") end
  else
    local _pv = t.props[prop]
    if S._is_rope(_pv) then _pv = S._rope_flat(_pv) end
    if _pv == nil then set_var(outvar, tostring(outvar) .. "-NOTFOUND")
    else set_var(outvar, _pv) end
  end
end)
reg("set_target_properties", function(args)
  -- set_target_properties(t1 [t2 ...] PROPERTIES k v ...)
  local _tnames = {}
  local _pi = 1
  while _pi <= #args and args[_pi] ~= "PROPERTIES" do _tnames[#_tnames+1] = args[_pi]; _pi = _pi + 1 end
  if #_tnames == 0 then return end
  if _tnames[1] == "PROPERTIES" then
    -- old form with PROPERTIES right after first target handled below via _tnames={t1}
  end
  for _, _tn in ipairs(_tnames) do
    local t = targets[resolve_target(_tn)]
    if t then
      local i = _pi
      while i <= #args do
        if args[i] == "PROPERTIES" then i = i + 1
        else
          local k = tostring(args[i]); local v = tostring(args[i+1] or "")
          if k == "OUTPUT_NAME" and v == "" then t.props[k] = nil else t.props[k] = v end
          if k == "INCLUDE_DIRECTORIES" then
            t.includes_priv = {}
            for _, part in ipairs(list_of(v)) do t.includes_priv[#t.includes_priv+1] = part end
          elseif k == "COMPILE_OPTIONS" or k == "COMPILE_FLAGS" then
            t.opts_priv = {}
            for _part in v:gmatch("[^; \t]+") do t.opts_priv[#t.opts_priv+1] = _part end
          elseif k == "LINK_FLAGS" then
            t.linkopts = {}
            for _, part in ipairs(list_of(v)) do t.linkopts[#t.linkopts+1] = part end
          elseif k == "INTERFACE_COMPILE_OPTIONS" then
            t.opts_pub = {}
            for _, part in ipairs(list_of(v)) do t.opts_pub[#t.opts_pub+1] = part end
          elseif k == "INTERFACE_INCLUDE_DIRECTORIES" then
            t.includes_pub = {}
            for _, part in ipairs(list_of(v)) do t.includes_pub[#t.includes_pub+1] = part end
          elseif k == "INTERFACE_COMPILE_DEFINITIONS" then
            t.defs_pub = {}
            for _, part in ipairs(list_of(v)) do t.defs_pub[#t.defs_pub+1] = part end
          elseif k == "INTERFACE_LINK_LIBRARIES" then
            t.link_libs = {}
            t.link_libs_pub = {}
            for _, part in ipairs(list_of(v)) do t.link_libs[#t.link_libs+1] = part; t.link_libs_pub[#t.link_libs_pub+1] = part end
          elseif k == "LINK_OPTIONS" then
            t.linkopts = {}
            for _part in v:gmatch("[^; \t]+") do t.linkopts[#t.linkopts+1] = _part end
          elseif k == "INTERFACE_LINK_OPTIONS" then
            t.linkopts_pub = {}
            for _part in v:gmatch("[^; \t]+") do t.linkopts_pub[#t.linkopts_pub+1] = _part end
          end
          i = i + 2
        end
      end
    end
  end
end)
reg("get_source_file_property", function(args)
  local outvar, src, prop = args[1], args[2], args[3]
  local sp = S.source_props or {}
  local v = nil
  local _key = S._source_prop_key(src)
  if sp[_key] and sp[_key][prop] ~= nil then v = sp[_key][prop] end
  if v == nil then
    set_var(outvar, "NOTFOUND")
  else
    set_var(outvar, v)
  end
end)
reg("set_source_files_properties", function(args)
  S.source_props = S.source_props or {}
  -- set_source_files_properties(src... PROPERTIES k v ...)
  local in_props = false; local curk = nil
  for _, a in ipairs(args) do
    if a == "PROPERTIES" then in_props = true
    elseif in_props then
      if not curk then curk = a; S._spk = curk
      else
        for i = 1, #args - 1 do end
        curk = nil
      end
    end
  end
  -- simpler second pass: collect srcs before PROPERTIES, pairs after
  -- Scope keywords (DIRECTORY / TARGET_DIRECTORY) are not source files.
  local srcs = {}; local pairs_ = {}; local props = false; local scope = false
  for _, a in ipairs(args) do
    local _a = tostring(a)
    if _a == "PROPERTIES" then props = true; scope = false
    elseif not props then
      if _a == "DIRECTORY" or _a == "TARGET_DIRECTORY" then scope = true
      elseif not scope and _a ~= "" then srcs[#srcs+1] = a end
    else pairs_[#pairs_+1] = a end
  end
  for _, src in ipairs(srcs) do
    local _sk = S._source_prop_key(src)
    S.source_props[_sk] = S.source_props[_sk] or {}
    for i = 1, #pairs_, 2 do S.source_props[_sk][pairs_[i]] = pairs_[i+1] or "" end
  end
end)

-- ============ project / language ============
reg("project", function(args)
  -- Like CMake, project() creates an empty CMAKE_BUILD_TYPE cache entry so
  -- project scripts can choose a default. cfake picks Custom after configure
  -- only when env build flags are present and the value is still empty.
  if cache_vars["CMAKE_BUILD_TYPE"] == nil then
    cache_vars["CMAKE_BUILD_TYPE"] = ""
    if scopes[1] then _scope_set(scopes[1], "CMAKE_BUILD_TYPE", "") end
  end
  local name = args[1] or "project"
  local version = ""; local langs = {}
  local i = 2
  local in_langs = false
  while i <= #args do
    local a = args[i]
    if a == "VERSION" then version = args[i+1] or ""; i = i + 2
    elseif a == "LANGUAGES" then in_langs = true; i = i + 1
    elseif a == "DESCRIPTION" then i = i + 2; in_langs = false
    elseif a == "HOMEPAGE_URL" then i = i + 2
    elseif in_langs then langs[#langs+1] = a; i = i + 1
    else i = i + 1 end
  end
  if #langs == 0 then langs = {"C", "CXX"} end
  do
    local _np = {}
    for _n in tostring(version):gmatch("[^%.]+") do _np[#_np+1] = tostring(tonumber(_n) or _n) end
    if #_np > 0 then version = table.concat(_np, ".") end
  end
  S.project_name = name
  local cur = cur_dir()
  local proj = {name = name, version = version, src = cur.src, bin = cur.bin}
  projects[#projects+1] = proj
  set_var(name .. "_VERSION", version)
  set_var("PROJECT_NAME", name)
  set_var("PROJECT_VERSION", version)
  set_var("CMAKE_PROJECT_NAME", name)
  set_var("CMAKE_PROJECT_VERSION", version)
  set_var("PROJECT_SOURCE_DIR", cur.src)
  set_var("PROJECT_BINARY_DIR", cur.bin)
  set_var(name .. "_SOURCE_DIR", cur.src)
  set_var(name .. "_BINARY_DIR", cur.bin)
  if #scopes > 1 then
    _scope_set(scopes[1], name .. "_SOURCE_DIR", cur.src)
    _scope_set(scopes[1], name .. "_BINARY_DIR", cur.bin)
  end
  set_var(name .. "_VERSION", version)
  -- version parts
  local parts = {}
  for n in version:gmatch("[^%.]+") do parts[#parts+1] = n end
  set_var(name .. "_VERSION_MAJOR", parts[1] or ""); set_var(name .. "_VERSION_MINOR", parts[2] or ""); set_var(name .. "_VERSION_PATCH", parts[3] or "")
  set_var("PROJECT_VERSION_MAJOR", parts[1] or ""); set_var("PROJECT_VERSION_MINOR", parts[2] or ""); set_var("PROJECT_VERSION_PATCH", parts[3] or "")
  set_var("CMAKE_PROJECT_VERSION_MAJOR", parts[1] or ""); set_var("CMAKE_PROJECT_VERSION_MINOR", parts[2] or ""); set_var("CMAKE_PROJECT_VERSION_PATCH", parts[3] or "")
  set_var("CMAKE_PROJECT_VERSION_TWEAK", parts[4] or "")
  do
    local _merged, _seen_l = {}, {}
    for _, _l in ipairs(S.languages or {}) do
      if not _seen_l[_l] then _seen_l[_l] = true; _merged[#_merged+1] = _l end
    end
    for _, _l in ipairs(langs) do
      if not _seen_l[_l] then _seen_l[_l] = true; _merged[#_merged+1] = _l end
    end
    S.languages = _merged
  end
  S.global_props = S.global_props or {}
  do
    local _el = {}
    for _l in tostring(S.global_props.ENABLED_LANGUAGES or ""):gmatch("[^;]+") do _el[_l] = true end
    for _, _l in ipairs(langs) do _el[_l] = true end
    local _eo = {}
    for _l in pairs(_el) do _eo[#_eo+1] = _l end
    table.sort(_eo)
    S.global_props.ENABLED_LANGUAGES = table.concat(_eo, ";")
  end
  for _, _lang in ipairs(langs) do
    if _lang == "C" then set_var("CMAKE_C_COMPILER_LOADED", "1"); set_var("CMAKE_C_COMPILER_ID", cache_vars["CMAKE_C_COMPILER_ID"] or S.tc.CMAKE_C_COMPILER_ID or "Unknown")
    elseif _lang == "CXX" then set_var("CMAKE_CXX_COMPILER_LOADED", "1"); set_var("CMAKE_CXX_COMPILER_ID", cache_vars["CMAKE_CXX_COMPILER_ID"] or S.tc.CMAKE_CXX_COMPILER_ID or "Unknown")
    elseif _lang == "ASM" or _lang == "ASM_NASM" or _lang == "ASM_MASM" then
      if commands["enable_language"] then commands["enable_language"]({_lang}) end
    end
  end
  if not S._dl_checked then
    S._dl_checked = true
    local _dlcode = "extern char dlopen(void);\nint main(void){ char (*p)(void) = dlopen; return p == (char (*)(void))0; }\n"
    local _dlok = false
    if _async_enabled() then local _o, _rc = repl.job_wait(repl.probe_link_async(false, _dlcode, "-ldl")); _dlok = (_rc == 0)
    else _dlok = repl.probe_link(false, _dlcode, "-ldl") end
    set_var("CMAKE_DL_LIBS", _dlok and "dl" or "")
  end
  if not S.project_done then S.project_done = true end
end)
reg("enable_language", function(args)
  local lang = tostring(args[1] or "C"):upper()
  S.languages = S.languages or {}
  local found = false; for _, l in ipairs(S.languages) do if l == lang then found = true end end
  if not found then S.languages[#S.languages+1] = lang end
  S.global_props = S.global_props or {}
  do
    local _el = {}
    for _l in tostring(S.global_props.ENABLED_LANGUAGES or ""):gmatch("[^;]+") do _el[_l] = true end
    _el[lang] = true
    local _eo = {}
    for _l in pairs(_el) do _eo[#_eo+1] = _l end
    table.sort(_eo)
    S.global_props.ENABLED_LANGUAGES = table.concat(_eo, ";")
  end
  -- set compiler id vars
  if lang == "C" then set_var("CMAKE_C_COMPILER_ID", cache_vars["CMAKE_C_COMPILER_ID"] or S.tc.CMAKE_C_COMPILER_ID or "Unknown"); set_var("CMAKE_C_COMPILER_LOADED", "1")
  elseif lang == "CXX" then set_var("CMAKE_CXX_COMPILER_ID", cache_vars["CMAKE_CXX_COMPILER_ID"] or S.tc.CMAKE_CXX_COMPILER_ID or "Unknown"); set_var("CMAKE_CXX_COMPILER_LOADED", "1") end
  -- ASM flavours: resolve the assembler from PATH (whatever the
  -- environment reaches) so emit can invoke nasm/as directly.
  if lang == "ASM_NASM" or lang == "ASM" or lang == "ASM_MASM" then
    local _prog = ({ASM_NASM = "nasm", ASM = "as", ASM_MASM = "ml64"})[lang]
    local _found = ""
    if _prog then
      local _h = io.popen("command -v " .. _prog .. " 2>/dev/null")
      if _h then local _o = _h:read("*l"); _h:close(); if _o and _o ~= "" then _found = _o end end
    end
    -- Preset wins: mono/btls sets CMAKE_ASM_COMPILER=${CMAKE_C_COMPILER}
    -- before enable_language(ASM), because plain GAS .S files need the
    -- C preprocessor. Oracle keeps the preset (cc) and drives it with
    -- -D/-I/-Wa flags. Only probe PATH when unset.
    if lang == "ASM_NASM" then
      local _preset = get_var("CMAKE_ASM_NASM_COMPILER") or ""
      if _preset == "" then _scope_set(scopes[1], "CMAKE_ASM_NASM_COMPILER", _found); cache_vars["CMAKE_ASM_NASM_COMPILER"] = _found end
      set_var("ASM_NASM_COMPILER", get_var("CMAKE_ASM_NASM_COMPILER") or _found)
      if get_var("CMAKE_ASM_NASM_OBJECT_FORMAT") == nil or get_var("CMAKE_ASM_NASM_OBJECT_FORMAT") == "" then
        local _sys = tostring(get_var("CMAKE_SYSTEM_NAME") or "Linux")
        local _proc = tostring(get_var("CMAKE_SYSTEM_PROCESSOR") or ""):lower()
        local _fmt = nil
        if _sys == "Windows" then
          if _proc == "x86_64" or _proc == "amd64" then _fmt = "win64" else _fmt = "win32" end
        elseif _sys == "Darwin" then
          if _proc == "x86_64" or _proc == "arm64" or _proc == "aarch64" then _fmt = "macho64" else _fmt = "macho32" end
        elseif _proc == "x86_64" or _proc == "amd64" or _proc == "aarch64" or _proc == "arm64" or _proc == "riscv64" or _proc == "ppc64le" or _proc == "ppc64" or _proc == "s390x" then
          _fmt = "elf64"
        elseif _proc == "i386" or _proc == "i486" or _proc == "i586" or _proc == "i686" or _proc == "x86" or _proc == "arm" then
          _fmt = "elf32"
        end
        if _fmt ~= nil then
          set_var("CMAKE_ASM_NASM_OBJECT_FORMAT", _fmt)
          _scope_set(scopes[1], "CMAKE_ASM_NASM_OBJECT_FORMAT", _fmt)
          cache_vars["CMAKE_ASM_NASM_OBJECT_FORMAT"] = _fmt
        end
      end
    end
    if lang == "ASM" then
      local _preset = get_var("CMAKE_ASM_COMPILER") or ""
      if _preset == "" then
        -- Real CMake defaults the ASM compiler to the C compiler driver,
        -- which handles preprocessed .S sources; in the cfake environment
        -- CC is the fakecc wrapper. Fall back to PATH as only when no C
        -- compiler is available.
        local _cpref = get_var("CMAKE_C_COMPILER") or ((S.tc and S.tc.CC) or "")
        if _cpref ~= "" then _found = _cpref end
        _scope_set(scopes[1], "CMAKE_ASM_COMPILER", _found); cache_vars["CMAKE_ASM_COMPILER"] = _found
      end
      set_var("ASM_COMPILER", get_var("CMAKE_ASM_COMPILER") or _found)
    end
    set_var("CMAKE_" .. lang .. "_COMPILER_LOADED", _found ~= "" and "1" or "")
    -- Projects may provide custom language information rules in
    -- CMAKE_MODULE_PATH (x265 ships CMakeASM_NASMInformation.cmake to pass
    -- ARCH_X86_64/PIC/HAVE_ALIGNED_STACK to nasm and override the compile
    -- template). Load those as CMake does instead of only using the emitter
    -- defaults.
    local _custom_info = nil
    for _, _mdir in ipairs(list_of(get_var("CMAKE_MODULE_PATH"))) do
      local _md = tostring(_mdir)
      if _md ~= "" then
        local _cand = _md .. "/CMake" .. lang .. "Information.cmake"
        if file_exists(_cand) then _custom_info = _cand; break end
      end
    end
    if _custom_info and S._do_include_file then S._do_include_file(_custom_info) end
  end
end)
reg("check_language", function(args)
  -- check_language(<lang> [result_var]): probe for a compiler for <lang>.
  -- Sets <lang>_COMPILER and CMAKE_<lang>_COMPILER when found via PATH
  -- (blog/5: whatever the environment reaches). Known mappings only;
  -- unknown languages stay empty so callers take their fallback path.
  local lang = tostring(args[1] or ""):upper()
  local outvar = args[2]
  local progvars = {ASM_NASM = "nasm", ASM = "as", ASM_MASM = "ml64"}
  local prog = progvars[lang]
  local found = nil
  if prog then
    local h = io.popen("command -v " .. prog .. " 2>/dev/null")
    if h then local o = h:read("*l"); h:close(); if o and o ~= "" then found = o end end
  end
  if lang == "ASM_NASM" then
    set_var("CMAKE_ASM_NASM_COMPILER", found or "")
    set_var("ASM_NASM_COMPILER", found or "")
    _scope_set(scopes[1], "CMAKE_ASM_NASM_COMPILER", found or ""); cache_vars["CMAKE_ASM_NASM_COMPILER"] = found or ""
  end
  if outvar then set_var(outvar, found or "") end
  if not found then set_var("CMAKE_" .. lang .. "_COMPILER_LOADED", "") end
end)
reg("enable_testing", function(args)
  set_var("BUILD_TESTING", get_var("BUILD_TESTING") or "ON")
  S.testing_enabled = true
end)

-- ============ targets ============
-- Variables that initialize target properties when a target is created.
-- A set() after add_library/add_executable must not retroactively apply
-- to the earlier target, unlike CMAKE_<LANG>_FLAGS which is read at
-- generate time for every target in the directory.
S._TARGET_INIT_VARS = {
  "CMAKE_POSITION_INDEPENDENT_CODE",
  "CMAKE_C_STANDARD",
  "CMAKE_C_EXTENSIONS",
  "CMAKE_CXX_STANDARD",
  "CMAKE_CXX_EXTENSIONS",
  "CMAKE_CXX_VISIBILITY_PRESET",
  "CMAKE_C_VISIBILITY_PRESET",
  "CMAKE_VISIBILITY_INLINES_HIDDEN",
  "CMAKE_AUTOMOC",
  "CMAKE_AUTOUIC",
  "CMAKE_ARCHIVE_OUTPUT_DIRECTORY",
  "CMAKE_LIBRARY_OUTPUT_DIRECTORY",
  "CMAKE_RUNTIME_OUTPUT_DIRECTORY",
  "CMAKE_ARCHIVE_OUTPUT_DIRECTORY_DEBUG",
  "CMAKE_ARCHIVE_OUTPUT_DIRECTORY_RELEASE",
  "CMAKE_ARCHIVE_OUTPUT_DIRECTORY_RELWITHDEBINFO",
  "CMAKE_ARCHIVE_OUTPUT_DIRECTORY_MINSIZEREL",
  "CMAKE_LIBRARY_OUTPUT_DIRECTORY_DEBUG",
  "CMAKE_LIBRARY_OUTPUT_DIRECTORY_RELEASE",
  "CMAKE_LIBRARY_OUTPUT_DIRECTORY_RELWITHDEBINFO",
  "CMAKE_LIBRARY_OUTPUT_DIRECTORY_MINSIZEREL",
  "CMAKE_RUNTIME_OUTPUT_DIRECTORY_DEBUG",
  "CMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE",
  "CMAKE_RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO",
  "CMAKE_RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL",
  "LIBRARY_OUTPUT_PATH",
  "ARCHIVE_OUTPUT_PATH",
  "EXECUTABLE_OUTPUT_PATH",
  "CMAKE_INSTALL_RPATH",
  "CMAKE_INSTALL_RPATH_USE_LINK_PATH",
  "CMAKE_BUILD_RPATH",
  "CMAKE_BUILD_WITH_INSTALL_RPATH",
  "CMAKE_LINK_DEPENDS_NO_SHARED",
  "CMAKE_SKIP_BUILD_RPATH",
  "CMAKE_SKIP_INSTALL_RPATH",
}
S._TARGET_INIT_VAR_SET = {}
for _, _n in ipairs(S._TARGET_INIT_VARS) do S._TARGET_INIT_VAR_SET[_n] = true end
S._capture_target_init_vars = function(t)
  local iv = {}
  for _, _n in ipairs(S._TARGET_INIT_VARS) do
    local _v = get_var(_n)
    if _v ~= nil then iv[_n] = _v end
  end
  t._init_vars = iv
end
S._snapshot_dir = function(d)
  if not d then return nil end
  -- include_directories/add_definitions/add_compile_definitions and
  -- directory properties are retroactive for every target in the directory;
  -- keep references to those tables. compile/link options, link dirs and
  -- link_libraries only affect targets created after them, so snapshot those.
  local c = {src = d.src, bin = d.bin, vars = d.vars, cfg_flags = d.cfg_flags,
             exclude_from_all = d.exclude_from_all,
             defines = d.defines, includes = d.includes, dir_props = d.dir_props}
  for _, k in ipairs({"compile_opts", "link_opts", "linkdirs", "link_libs"}) do
    local arr = {}
    for _, v in ipairs(d[k] or {}) do arr[#arr+1] = v end
    c[k] = arr
  end
  return c
end
local function add_target(name, ttype, srcs, ctx)
  name = tostring(name)
  if name == "" then fatal("add_library/add_executable with empty target name") end
  if targets[name] or alias_map[name] then
    if not alias_map[name] and target_redefinable_from(name, cur_dir().src) then
      local _key = cur_dir().src .. "|" .. name
      if not scoped_targets[_key] then
        local _st = {name = name, type = ttype, sources = {}, link_libs = {}, includes_priv = {}, includes_pub = {},
          defs_priv = {}, defs_pub = {}, opts_priv = {}, opts_pub = {}, linkopts = {}, linkopts_pub = {}, linkdirs = {},
          props = {}, dir_src = cur_dir().src, dir_bin = cur_dir().bin, lang = "C", _dir_rec = S._snapshot_dir(cur_dir()), _scoped_dup = true}
        for _, _v in ipairs(cur_dir().linkdirs or {}) do _st.linkdirs[#_st.linkdirs+1] = tostring(_v) end
        if cur_dir().exclude_from_all then _st.props.EXCLUDE_FROM_ALL = "TRUE" end
        S._capture_target_init_vars(_st)
        scoped_targets[_key] = _st
        if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE scoped duplicate target " .. name .. " in " .. cur_dir().src .. "\n") end
        return _st
      end
      return scoped_targets[_key]
    end
    if os.getenv("CFAKE_TRACE_TARGETS") then
      local _cn = S._cur_node
      io.stderr:write("TRACE duplicate target " .. name .. " at " .. tostring(_cn and _cn.file) .. ":" .. tostring(_cn and _cn.line) .. " cmd=" .. tostring(_cn and _cn.orig) .. "\n")
      local _ot = targets[name]
      if _ot then io.stderr:write("TRACE existing target dir_src=" .. tostring(_ot.dir_src) .. " type=" .. tostring(_ot.type) .. "\n") end
    end
    fatal("duplicate target: " .. name)
  end
  if os.getenv("CFAKE_TRACE_TARGETS") and (name:find("mtmd") or os.getenv("CFAKE_TRACE_ALL_TARGETS")) then
    local _cn = S._cur_node
    io.stderr:write("TRACE create target " .. name .. " at " .. tostring(_cn and _cn.file) .. ":" .. tostring(_cn and _cn.line) .. " cmd=" .. tostring(_cn and _cn.orig) .. "\n")
  end
  local t = {name = name, type = ttype, sources = {}, link_libs = {}, includes_priv = {}, includes_pub = {},
    defs_priv = {}, defs_pub = {}, opts_priv = {}, opts_pub = {}, linkopts = {}, linkopts_pub = {}, linkdirs = {},
    props = {}, dir_src = cur_dir().src, dir_bin = cur_dir().bin, lang = "C", _dir_rec = S._snapshot_dir(cur_dir())}
  if cur_dir().exclude_from_all then t.props.EXCLUDE_FROM_ALL = "TRUE" end
  -- Directory link_directories() applies only to targets created after it.
  for _, _v in ipairs(cur_dir().linkdirs or {}) do t.linkdirs[#t.linkdirs+1] = tostring(_v) end
  S._capture_target_init_vars(t)
  for _, s in ipairs(srcs or {}) do for _, part in ipairs(list_of(tostring(s):gsub("\001", ";"))) do
    local _to = tostring(part):match("^%$<TARGET_OBJECTS:(.+)>$")
    if _to then
      local _ot = targets[resolve_target(_to)]
      if _ot then
        t._from_obj = t._from_obj or {}
        for _, _os in ipairs(_ot.sources or {}) do
          local _oss = tostring(_os)
          if _oss:sub(1,1) ~= "/" and _ot.dir_src and _oss:sub(1, #_ot.dir_src + 1) ~= _ot.dir_src .. "/" then
            _oss = _ot.dir_src .. "/" .. _oss
          end
          t._from_obj[_oss] = _ot.name
          t.sources[#t.sources+1] = _oss
        end
      end
    else
      t.sources[#t.sources+1] = part
    end
  end end
  targets[name] = t; target_order[#target_order+1] = name
  if S._pending_deps and S._pending_deps[name] then
    t.props.DEPENDS_ON = ((t.props.DEPENDS_ON and (t.props.DEPENDS_ON .. ";") or "") .. S._pending_deps[name])
    S._pending_deps[name] = nil
  end
  return t
end
function target_output_path(t)
  local outname = t.props.OUTPUT_NAME
  if outname == nil or outname == false or outname == "" then outname = t.name end
  if tostring(outname):find("$<", 1, true) then outname = expand_genex_in_string(tostring(outname), t.name) end
  local prefix = t.props.PREFIX
  local suffix = t.props.SUFFIX
  -- Honour output directory properties (CMAKE_RUNTIME_OUTPUT_DIRECTORY
  -- and friends) like the emitter does. $<TARGET_FILE:...> otherwise
  -- points at the binary subdir while the file lands in bin/ etc.
  -- (WebKit LLIntOffsetsExtractor: asm.rb opens the wrong path).
  local dir = t.dir_bin
  if S._target_out_dir_abs then dir = S._target_out_dir_abs(t) end
  if t.type == "STATIC" then
    if prefix == nil then prefix = "lib" end
    if suffix == nil then suffix = ".a" end
    return dir .. "/" .. prefix .. outname .. suffix
  elseif t.type == "SHARED" or t.type == "MODULE" then
    if t.type == "MODULE" then
      if prefix == nil then prefix = "lib" end
      if suffix == nil then suffix = ".so" end
      return dir .. "/" .. prefix .. outname .. suffix
    end
    if prefix == nil then prefix = "lib" end
    local ver = t.props.VERSION
    if suffix == nil then suffix = ver and (".so." .. ver) or ".so" end
    return dir .. "/" .. prefix .. outname .. suffix
  elseif t.type == "EXECUTABLE" then
    return dir .. "/" .. outname
  elseif t.type == "OBJECT" then
    return dir .. "/" .. outname .. ".o"
  end
  return dir .. "/" .. outname
end
local function asm_enabled()
  for _, _l in ipairs(S.languages or {}) do
    if _l == "ASM" or _l == "ASM_NASM" or _l == "ASM_MASM" then return true end
  end
  return false
end
S._cls_cache = S._cls_cache or {}
classify_source = function(path)
  local ext = tostring(path):match("%.[%w+%+]*$") or ""
  local hit = S._cls_cache[ext]
  if hit ~= nil then
    if hit == "ASM" then return asm_enabled() and "ASM" or "OTHER" end
    return hit
  end
  local low = ext:lower()
  local r = "OTHER"
  if low == ".h" or low == ".hpp" or low == ".hh" or low == ".hxx" or low == ".in" then r = "HEADER"
  elseif ext == ".C" then r = "CXX"
  elseif low == ".c" then r = "C"
  elseif low == ".cpp" or low == ".cxx" or low == ".cc" or low == ".c++" then r = "CXX"
  elseif low == ".s" or low == ".asm" then r = "ASM"
  elseif low == ".o" or low == ".obj" then r = "OBJECT" end
  S._cls_cache[ext] = r
  if r == "ASM" then return asm_enabled() and "ASM" or "OTHER" end
  return r
end
S.classify_source = classify_source
local function parse_lib_type_and_srcs(args, start)
  -- add_library(name [STATIC|SHARED|MODULE|OBJECT|INTERFACE|UNKNOWN] [IMPORTED|ALIAS] [GLOBAL] [EXCLUDE_FROM_ALL] srcs...)
  local ttype = nil; local imported = false; local alias = false; local exclude = false; local global = false; local srcs = {}
  for i = start, #args do
    local a = args[i]
    if a == "STATIC" or a == "SHARED" or a == "MODULE" or a == "OBJECT" or a == "INTERFACE" or a == "UNKNOWN" then ttype = a
    elseif a == "IMPORTED" then imported = true
    elseif a == "ALIAS" then alias = true
    elseif a == "EXCLUDE_FROM_ALL" then exclude = true
    elseif a == "GLOBAL" then global = true
    else srcs[#srcs+1] = a end
  end
  return ttype, imported, alias, srcs, exclude, global
end
S._create_scoped_imported = function(name, ttype, d, global)
  local r = S._resolve_target_base(name)
  local key = r .. "\0scoped\0" .. tostring(d)
  local t = {name = r, type = ttype or "UNKNOWN", sources = {}, link_libs = {}, includes_priv = {}, includes_pub = {},
    defs_priv = {}, defs_pub = {}, opts_priv = {}, opts_pub = {}, linkopts = {}, linkopts_pub = {}, linkdirs = {},
    props = {}, dir_src = d, dir_bin = cur_dir() and cur_dir().bin, lang = "C", imported = true,
    imported_global = global or false, _imported_key = key, _scoped_dup = true}
  if cur_dir() and cur_dir().exclude_from_all then t.props.EXCLUDE_FROM_ALL = "TRUE" end
  S._capture_target_init_vars(t)
  S._imported_scoped[r] = S._imported_scoped[r] or {}
  S._imported_scoped[r][d] = t
  targets[key] = t
  scoped_targets[d .. "|" .. r] = t
  return t
end
reg("add_library", function(args)
  local name = args[1]
  local ttype, imported, alias, srcs, exclude, global = parse_lib_type_and_srcs(args, 2)
  if alias then
    alias_map[tostring(name)] = tostring(srcs[1] or "")
    return
  end
  if imported then
    local d = (cur_dir() and cur_dir().src) or ""
    local r = S._resolve_target_base(name)
    local existing = targets[r]
    if existing and existing.imported then
      local skey = S._resolve_imported_scoped(r, d)
      if skey ~= r then
        local st = targets[skey]
        if st then
          if global then st.imported_global = true end
          return st
        end
      end
      if target_visible_from(name, d) then
        S._imported_dirs = S._imported_dirs or {}
        S._imported_dirs[r] = S._imported_dirs[r] or {}
        S._imported_dirs[r][d] = true
        if global then existing.imported_global = true end
        return existing
      end
      local st = S._create_scoped_imported(name, ttype or "UNKNOWN", d, global)
      if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE scoped imported target " .. tostring(name) .. " in " .. tostring(d) .. "\n") end
      return st
    end
    local t = add_target(name, ttype or "UNKNOWN", {}, nil)
    t.imported = true
    if global then t.imported_global = true end
    local rr = S._resolve_target_base(name)
    S._imported_dirs = S._imported_dirs or {}
    S._imported_dirs[rr] = S._imported_dirs[rr] or {}
    S._imported_dirs[rr][d] = true
    return t
  end
  if not ttype then
    local bs = get_var("BUILD_SHARED_LIBS")
    if truthy(bs) then ttype = "SHARED" else ttype = "STATIC" end
  end
  if ttype == "UNKNOWN" then ttype = "STATIC" end
  local t = add_target(name, ttype, srcs)
  if exclude then t.props.EXCLUDE_FROM_ALL = "TRUE" end
  -- language guess
  for _, s in ipairs(srcs) do if classify_source(s) == "CXX" then t.lang = "CXX" end end
  if ttype == "INTERFACE" then t.lang = "INTERFACE" end
end)
reg("add_executable", function(args)
  local name = args[1]
  local ttype = nil; local srcs = {}; local imported = false; local exclude = false; local global_exec = false
  for i = 2, #args do
    local a = args[i]
    if a == "WIN32" or a == "MACOSX_BUNDLE" then
    elseif a == "IMPORTED" then imported = true
    elseif a == "EXCLUDE_FROM_ALL" then exclude = true
    elseif a == "GLOBAL" then global_exec = true
    elseif a == "ALIAS" then alias_map[tostring(name)] = tostring(args[i+1]); return
    else srcs[#srcs+1] = a end
  end
  if imported then
    local d = (cur_dir() and cur_dir().src) or ""
    local r = S._resolve_target_base(name)
    local existing = targets[r]
    if existing and existing.imported then
      local skey = S._resolve_imported_scoped(r, d)
      if skey ~= r then
        local st = targets[skey]
        if st then
          if global_exec then st.imported_global = true end
          return st
        end
      end
      if target_visible_from(name, d) then
        S._imported_dirs = S._imported_dirs or {}
        S._imported_dirs[r] = S._imported_dirs[r] or {}
        S._imported_dirs[r][d] = true
        if global_exec then existing.imported_global = true end
        return existing
      end
      local st = S._create_scoped_imported(name, "EXECUTABLE", d, global_exec)
      st.type = "EXECUTABLE"
      return st
    end
  end
  local t = add_target(name, "EXECUTABLE", srcs)
  if exclude then t.props.EXCLUDE_FROM_ALL = "TRUE" end
  if imported then
    t.imported = true
    if global_exec then t.imported_global = true end
    local r = resolve_target(name)
    local d = (cur_dir() and cur_dir().src) or ""
    S._imported_dirs = S._imported_dirs or {}
    S._imported_dirs[r] = S._imported_dirs[r] or {}
    S._imported_dirs[r][d] = true
  end
  for _, s in ipairs(srcs) do if classify_source(s) == "CXX" then t.lang = "CXX" end end
end)
reg("add_custom_target", function(args, ctx)
  local name = args[1]
  local command = {}; local depends = {}; local all = false; local exclude = false; local byproducts = {}; local workdir = nil
  local verbatim = false
  local expand_lists = false
  local argq = (ctx and (ctx._qflags or ctx.qflags)) or nil
  local i = 2
  local mode = nil
  while i <= #args do
    local a = args[i]
    if a == "EXCLUDE_FROM_ALL" then exclude = true; i = i + 1
    elseif a == "COMMAND" then mode = "COMMAND"; i = i + 1
    elseif a == "DEPENDS" then mode = "DEPENDS"; i = i + 1
    elseif a == "BYPRODUCTS" then mode = "BYPRODUCTS"; i = i + 1
    elseif a == "ALL" then all = true; i = i + 1
    elseif a == "USES_TERMINAL" or a == "COMMENT" or a == "WORKING_DIRECTORY" or a == "COMMAND_EXPAND_LISTS" then
      if a == "WORKING_DIRECTORY" then workdir = args[i+1]; i = i + 1 end
      if a == "COMMAND_EXPAND_LISTS" then expand_lists = true end
      i = i + 1
    elseif a == "DEPFILE" or a == "JOB_POOL" or a == "JOB_SERVER_AWARE" then i = i + 2
    elseif a == "VERBATIM" then verbatim = true; i = i + 1
    else
      if mode == "COMMAND" then command[#command+1] = tostring(a)
      elseif mode == "DEPENDS" then depends[#depends+1] = tostring(a)
      elseif mode == "BYPRODUCTS" then byproducts[#byproducts+1] = tostring(a)
      elseif mode == nil and #command == 0 and tostring(a) ~= "" then command[#command+1] = tostring(a) end
      i = i + 1
    end
  end
  local _segments = {}
  local _segq = {}
  do
    local _in_cmd = false
    local _cur = {}
    local _curq = {}
    local _ai2 = 1
    for _, _a in ipairs(args) do
      if _a == "COMMAND" then
        if _in_cmd and #_cur > 0 then _segments[#_segments+1] = _cur; _segq[#_segq+1] = _curq; _cur = {}; _curq = {} end
        _in_cmd = true
      elseif _in_cmd then
        if _a == "DEPENDS" or _a == "BYPRODUCTS" or _a == "ALL" or _a == "EXCLUDE_FROM_ALL" or _a == "COMMENT" or _a == "WORKING_DIRECTORY" or _a == "VERBATIM" or _a == "USES_TERMINAL" or _a == "COMMAND_EXPAND_LISTS" or _a == "DEPFILE" or _a == "JOB_POOL" or _a == "JOB_SERVER_AWARE" then
          _in_cmd = false
        else
          _cur[#_cur+1] = _a
          _curq[#_curq+1] = (argq and argq[_ai2]) or false
        end
      end
      _ai2 = _ai2 + 1
    end
    if #_cur > 0 then _segments[#_segments+1] = _cur; _segq[#_segq+1] = _curq end
    if #_segments == 0 and #command > 0 then _segments = {command}; _segq = {{}} for _k=1,#command do _segq[1][_k] = (argq and argq[_k]) or false end end
  end
  customs[#customs+1] = {kind = "target", name = tostring(name), all = all and not exclude, exclude = exclude, command = command, segments = _segments, depends = depends, byproducts = byproducts, dir = cur_dir(), workdir = workdir, _qflags = (ctx and (ctx._qflags or ctx.qflags)) or nil, verbatim = verbatim, expand_lists = expand_lists, segq = _segq}
  custom_targets[tostring(name)] = true
end)
reg("add_custom_command", function(args, ctx)
  local outputs = {}; local depends = {}; local command = {}; local comment = nil
  local main_dep = nil; local byproducts = {}; local workdir = nil; local target_mode = nil
  local verbatim = false
  local expand_lists = false
  local i = 1; local mode = nil
  local argq = (ctx and (ctx._qflags or ctx.qflags)) or nil
  while i <= #args do
    local a = args[i]
    if a == "OUTPUT" then mode = "OUTPUT"; i = i + 1
    elseif a == "BYPRODUCTS" then mode = "BYPRODUCTS"; i = i + 1
    elseif a == "DEPENDS" then mode = "DEPENDS"; i = i + 1
    elseif a == "MAIN_DEPENDENCY" then mode = "MAIN"; i = i + 1
    elseif a == "COMMAND" then mode = "COMMAND"; i = i + 1
    elseif a == "TARGET" then target_mode = args[i+1]; mode = "TARGET"; i = i + 2
    elseif a == "POST_BUILD" or a == "PRE_BUILD" or a == "PRE_LINK" then mode = "PHASE"; i = i + 1
    elseif a == "COMMENT" then comment = args[i+1]; mode = nil; i = i + 2
    elseif a == "WORKING_DIRECTORY" then workdir = args[i+1]; mode = nil; i = i + 2
    elseif a == "DEPFILE" or a == "JOB_POOL" or a == "JOB_SERVER_AWARE" then mode = nil; i = i + 2
    elseif a == "VERBATIM" then verbatim = true; i = i + 1
    elseif a == "USES_TERMINAL" or a == "COMMAND_EXPAND_LISTS" or a == "DEPENDS_EXPLICIT_ONLY" then
      if a == "COMMAND_EXPAND_LISTS" then expand_lists = true end
      i = i + 1
    else
      if mode == "OUTPUT" then outputs[#outputs+1] = tostring(a)
      elseif mode == "BYPRODUCTS" then byproducts[#byproducts+1] = tostring(a)
      elseif mode == "DEPENDS" then depends[#depends+1] = tostring(a)
      elseif mode == "MAIN" then main_dep = tostring(a)
      elseif mode == "COMMAND" then command[#command+1] = tostring(a)
      elseif mode == "TARGET" then command[#command+1] = tostring(a) end
      i = i + 1
    end
  end
  -- multiple COMMAND segments preserved as segments list for emission joined by &&
  local segments = {}
  local segq = {}
  do
    local curseg = {}
    local curq = {}
    local _ai = 1
    -- command[] currently has COMMAND keywords stripped; re-split not possible here.
    -- Instead handled below by re-scanning args for COMMAND boundaries.
    local in_cmd = false
    for _, a in ipairs(args) do
      if a == "COMMAND" then
        if in_cmd and #curseg > 0 then segments[#segments+1] = curseg; segq[#segq+1] = curq; curseg = {}; curq = {} end
        in_cmd = true
      elseif in_cmd then
        -- stop collecting at mode keywords that end the command list
        if a == "OUTPUT" or a == "DEPENDS" or a == "BYPRODUCTS" or a == "COMMENT" or a == "WORKING_DIRECTORY" or a == "VERBATIM" or a == "USES_TERMINAL" or a == "COMMAND_EXPAND_LISTS" or a == "DEPENDS_EXPLICIT_ONLY" or a == "MAIN_DEPENDENCY" or a == "TARGET" or a == "POST_BUILD" or a == "PRE_BUILD" or a == "PRE_LINK" or a == "DEPFILE" or a == "JOB_POOL" or a == "JOB_SERVER_AWARE" then
          in_cmd = false
        else
          curseg[#curseg+1] = a
          curq[#curq+1] = (argq and argq[_ai]) or false
        end
      end
      _ai = _ai + 1
    end
    if #curseg > 0 then segments[#segments+1] = curseg; segq[#segq+1] = curq end
    if #segments == 0 then segments = {command}; segq = {{}} for _k=1,#command do segq[1][_k] = (argq and argq[_k]) or false end end
  end
  -- Preserve per-arg quoted flags for quoted-empty emission
  -- (boringssl perlasm '' flavor arg). Handler ctx is the dispatch
  -- node (transpiled: file/line only) or the real node (interpreted).
  -- Transpiled quoted empties arrive as {} tables in flat args and
  -- are tagged below from the flat shape instead.
  local _cqf = nil
  if ctx and ctx._qflags then _cqf = ctx._qflags
  elseif ctx and ctx.qflags then _cqf = ctx.qflags end
  if target_mode then
    customs[#customs+1] = {kind = "target_phase", target = target_mode, command = command, segments = segments, depends = depends, dir = cur_dir(), phase = "POST_BUILD", workdir = workdir, _qflags = _cqf, verbatim = verbatim, expand_lists = expand_lists, segq = segq}
  else
    if main_dep then depends[#depends+1] = main_dep end
    -- CMake marks custom command OUTPUT files GENERATED so configure-time
    -- source header collection sees files produced in the build tree.
    S.source_props = S.source_props or {}
    for _, _o in ipairs(outputs) do
      local _ok = S._source_prop_key(_o)
      S.source_props[_ok] = S.source_props[_ok] or {}
      S.source_props[_ok].GENERATED = "1"
    end
    customs[#customs+1] = {kind = "output", outputs = outputs, byproducts = byproducts, depends = depends, command = command, segments = segments, dir = cur_dir(), workdir = workdir, comment = comment, _qflags = _cqf, verbatim = verbatim, expand_lists = expand_lists, segq = segq}
  end
end)

-- Qt5 tool commands (qt5_wrap_ui / qt5_add_resources / qt5_add_translation).
-- Qt config files publish tools as imported executable targets
-- (Qt5::uic, Qt5::rcc, Qt5::lrelease, Qt5::lupdate) and variables
-- Qt5Widgets_UIC_EXECUTABLE / Qt5Core_RCC_EXECUTABLE /
-- Qt5_LRELEASE_EXECUTABLE / Qt5_LUPDATE_EXECUTABLE holding the target name.
local function qt_tool_path(varnames, toolname)
  for _, vn in ipairs(varnames) do
    local v = get_var(vn)
    if v and v ~= "" then
      local tt = targets[resolve_target(tostring(v))]
      if tt and tt.imported then
        local loc = tt.props.IMPORTED_LOCATION or ""
        if loc == "" then for _k, _v in pairs(tt.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then loc = _v; break end end end
        if loc ~= "" then
        local _lp = loc:gsub("^//+", "/")
        if file_exists(_lp) then return _lp end
        -- Dead imported location (sabotage Qt5 LinguistTools points
        -- at //bin/lrelease which does not exist; only lrelease5
        -- does). Fall through to sibling/PATH resolution below
        -- instead of emitting a rule that fails at build time.
      end
      end
      if tostring(v):sub(1,1) == "/" then return tostring(v) end
    end
  end
  local _qc = targets["Qt6::Core"] or targets["Qt5::Core"] or targets["Qt6::Widgets"] or targets["Qt5::Widgets"] or targets["Qt4::QtCore"]
  if _qc then
    local _qloc = _qc.props.IMPORTED_LOCATION or ""
    if _qloc == "" then for _k, _v in pairs(_qc.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then _qloc = _v; break end end end
    if _qloc ~= "" then
      local _bindir = dirname(dirname(_qloc:gsub("^//+", "/")))
      local _tnames = {toolname}
      if toolname == "uic" then _tnames = {"uic", "uic5", "uic6", "uic4"}
      elseif toolname == "moc" then _tnames = {"moc", "moc5", "moc6", "moc4"}
      elseif toolname == "rcc" then _tnames = {"rcc", "rcc5", "rcc6", "rcc4"}
      elseif toolname == "lrelease" then _tnames = {"lrelease", "lrelease5", "lrelease6", "lrelease4"}
      elseif toolname == "lupdate" then _tnames = {"lupdate", "lupdate5", "lupdate6", "lupdate4"} end
      for _, _tn in ipairs(_tnames) do
        for _, _cand in ipairs({_bindir .. "/bin/" .. _tn, _bindir .. "/libexec/" .. _tn}) do
          if file_exists(_cand) then return _cand end
        end
      end
      -- Sabotage root-linked payloads: import prefix is "/" so the
      -- sibling probe above misses /opt/qt*/bin. Fixed dirs only.
      for _, _tn in ipairs(_tnames) do
        for _, _cand in ipairs({"/bin/" .. _tn, "/usr/bin/" .. _tn, "/opt/qt5/bin/" .. _tn, "/opt/qt6/bin/" .. _tn, "/opt/qt4/bin/" .. _tn}) do
          if file_exists(_cand) then return _cand end
        end
      end
    end
  end
  for _, _tn in ipairs({toolname, toolname .. "5", toolname .. "6", toolname .. "4"}) do
    local _h = io.popen("command -v " .. _tn .. " 2>/dev/null")
    if _h then local _p = (_h:read("*l") or ""):gsub("%s+$", ""); _h:close(); if _p ~= "" then return _p end end
  end
  return toolname
end
local function qt_abs_input(f)
  f = tostring(f)
  if f:sub(1,1) == "/" then return f end
  return cur_dir().src .. "/" .. f
end
reg("qt5_wrap_ui", function(args)
  local outvar = args[1]
  do local _fa = {outvar}; for i = 2, #args do for _, part in ipairs(list_of(tostring(args[i]))) do _fa[#_fa+1] = part end end; args = _fa end
  local uic = qt_tool_path({"Qt5Widgets_UIC_EXECUTABLE", "QT_UIC_EXECUTABLE"}, "uic")
  local outs = {}
  local opts = {}
  local in_opts = false
  for i = 2, #args do
    if args[i] == "OPTIONS" then in_opts = true
    elseif in_opts then opts[#opts+1] = tostring(args[i])
    else
      local infile = qt_abs_input(args[i])
      local outfile = cur_dir().bin .. "/ui_" .. stem_of(basename(tostring(args[i]))) .. ".h"
      local cmd = {uic}
      for _, o in ipairs(opts) do cmd[#cmd+1] = o end
      cmd[#cmd+1] = "-o"; cmd[#cmd+1] = outfile; cmd[#cmd+1] = infile
      customs[#customs+1] = {kind = "output", outputs = {outfile}, byproducts = {}, depends = {infile}, command = cmd, segments = {cmd}, dir = cur_dir(), workdir = nil, comment = nil}
      outs[#outs+1] = outfile
    end
  end
  set_var(outvar, join_list(outs))
end)
local function qt_wrap_ui_impl(args)
  local outvar = args[1]
  do local _fa = {outvar}; for i = 2, #args do for _, part in ipairs(list_of(tostring(args[i]))) do _fa[#_fa+1] = part end end; args = _fa end
  local uic = qt_tool_path({"Qt6Widgets_UIC_EXECUTABLE", "Qt5Widgets_UIC_EXECUTABLE", "QT_UIC_EXECUTABLE"}, "uic")
  local outs = {}
  local opts = {}
  local in_opts = false
  for i = 2, #args do
    if args[i] == "OPTIONS" then in_opts = true
    elseif in_opts then opts[#opts+1] = tostring(args[i])
    else
      local infile = qt_abs_input(args[i])
      local outfile = cur_dir().bin .. "/ui_" .. stem_of(basename(tostring(args[i]))) .. ".h"
      local cmd = {uic}
      for _, o in ipairs(opts) do cmd[#cmd+1] = o end
      cmd[#cmd+1] = "-o"; cmd[#cmd+1] = outfile; cmd[#cmd+1] = infile
      customs[#customs+1] = {kind = "output", outputs = {outfile}, byproducts = {}, depends = {infile}, command = cmd, segments = {cmd}, dir = cur_dir(), workdir = nil, comment = nil}
      outs[#outs+1] = outfile
    end
  end
  set_var(outvar, join_list(outs))
end
reg("qt6_wrap_ui", qt_wrap_ui_impl)
reg("qt_wrap_ui", qt_wrap_ui_impl)
reg("qt5_add_resources", function(args)
  local outvar = args[1]
  local _prev_res = get_var(outvar)
  do local _fa = {outvar}; for i = 2, #args do for _, part in ipairs(list_of(tostring(args[i]))) do _fa[#_fa+1] = part end end; args = _fa end
  local rcc = qt_tool_path({"Qt5Core_RCC_EXECUTABLE", "QT_RCC_EXECUTABLE"}, "rcc")
  local outs = {}
  local opts = {}
  local in_opts = false
  for i = 2, #args do
    if args[i] == "OPTIONS" then in_opts = true
    elseif in_opts then opts[#opts+1] = tostring(args[i])
    else
      local infile = qt_abs_input(args[i])
      local stem = stem_of(basename(tostring(args[i])))
      local outfile = cur_dir().bin .. "/qrc_" .. stem .. ".cpp"
      local cmd = {rcc}
      for _, o in ipairs(opts) do cmd[#cmd+1] = o end
      cmd[#cmd+1] = "--name"; cmd[#cmd+1] = stem; cmd[#cmd+1] = "--output"; cmd[#cmd+1] = outfile; cmd[#cmd+1] = infile
      customs[#customs+1] = {kind = "output", outputs = {outfile}, byproducts = {}, depends = {infile}, command = cmd, segments = {cmd}, dir = cur_dir(), workdir = nil, comment = nil}
      outs[#outs+1] = outfile
    end
  end
  if _prev_res and _prev_res ~= "" then set_var(outvar, _prev_res .. ";" .. join_list(outs)) else set_var(outvar, join_list(outs)) end
end)
reg("qt5_add_translation", function(args)
  local outvar = args[1]
  local _prev_tr = get_var(outvar)
  do local _fa = {outvar}; for i = 2, #args do for _, part in ipairs(list_of(tostring(args[i]))) do _fa[#_fa+1] = part end end; args = _fa end
  local lrelease = qt_tool_path({"Qt5_LRELEASE_EXECUTABLE", "QT_LRELEASE_EXECUTABLE"}, "lrelease")
  local outs = {}
  for i = 2, #args do
    if args[i] == "OPTIONS" then break end
    local infile = qt_abs_input(args[i])
    local tsname = basename(tostring(args[i]))
    local qmname = tsname:gsub("%.ts$", ".qm")
    local outfile = cur_dir().bin .. "/" .. qmname
    local cmd = {lrelease}
    cmd[#cmd+1] = "-qm"; cmd[#cmd+1] = outfile; cmd[#cmd+1] = infile
    customs[#customs+1] = {kind = "output", outputs = {outfile}, byproducts = {}, depends = {infile}, command = cmd, segments = {cmd}, dir = cur_dir(), workdir = nil, comment = nil}
    outs[#outs+1] = outfile
  end
  if _prev_tr and _prev_tr ~= "" then set_var(outvar, _prev_tr .. ";" .. join_list(outs)) else set_var(outvar, join_list(outs)) end
end)
reg("qt5_create_translation", function(args)
  -- qt5_create_translation(qm_files ts_files... sources...): run lupdate then lrelease per ts.
  local outvar = args[1]
  local _prev_ct = get_var(outvar)
  do local _fa = {outvar}; for i = 2, #args do for _, part in ipairs(list_of(tostring(args[i]))) do _fa[#_fa+1] = part end end; args = _fa end
  local lrelease = qt_tool_path({"Qt5_LRELEASE_EXECUTABLE", "QT_LRELEASE_EXECUTABLE"}, "lrelease")
  local lupdate = qt_tool_path({"Qt5_LUPDATE_EXECUTABLE", "QT_LUPDATE_EXECUTABLE"}, "lupdate")
  local tsfiles = {}; local srcfiles = {}
  for i = 2, #args do
    if args[i] == "OPTIONS" then break end
    local a = tostring(args[i])
    if a:sub(-3) == ".ts" then tsfiles[#tsfiles+1] = qt_abs_input(a) else srcfiles[#srcfiles+1] = qt_abs_input(a) end
  end
  local outs = {}
  for _, ts in ipairs(tsfiles) do
    local qm = ts:gsub("%.ts$", ".qm")
    local cmd1 = {lupdate}
    for _, s in ipairs(srcfiles) do cmd1[#cmd1+1] = s end
    cmd1[#cmd1+1] = "-ts"; cmd1[#cmd1+1] = ts
    local cmd2 = {lrelease, "-qm", qm, ts}
    local deps = {ts}
    for _, s in ipairs(srcfiles) do deps[#deps+1] = s end
    customs[#customs+1] = {kind = "output", outputs = {qm}, byproducts = {ts}, depends = deps, command = cmd1, segments = {cmd1, cmd2}, dir = cur_dir(), workdir = nil, comment = nil}
    outs[#outs+1] = qm
  end
  if _prev_ct and _prev_ct ~= "" then set_var(outvar, _prev_ct .. ";" .. join_list(outs)) else set_var(outvar, join_list(outs)) end
end)

reg("add_dependencies", function(args)
  local tname = args[1]
  local t = targets[resolve_target(tname)]
  if t then
    t.props.DEPENDS_ON = ((t.props.DEPENDS_ON and (t.props.DEPENDS_ON .. ";") or "") .. table.concat(args, ";", 2, #args))
  else
    -- custom target depends: find it
    local _found_ct = false
    for _, c in ipairs(customs) do if c.kind == "target" and c.name == tname then
      _found_ct = true
      for i = 2, #args do c.depends[#c.depends+1] = tostring(args[i]) end
    end end
    if not _found_ct then
      -- Forward reference: the library target does not exist yet
      -- (WebKit WEBKIT_MAKE_FORWARDING_HEADERS calls
      -- add_dependencies(PAL PALForwardingHeaders) before
      -- WEBKIT_FRAMEWORK_DECLARE creates PAL in PAL order, and
      -- likewise for JavaScriptCore). Queue the edge and apply it
      -- when add_library/add_executable creates the target.
      S._pending_deps = S._pending_deps or {}
      local _rn = tostring(tname)
      S._pending_deps[_rn] = ((S._pending_deps[_rn] and (S._pending_deps[_rn] .. ";") or "") .. table.concat(args, ";", 2, #args))
    end
  end
end)
local function scope_items(args, from)
  -- target_include_directories(tgt PRIVATE|PUBLIC|INTERFACE dirs...)* and variants without scope keyword (old plain signature = PUBLIC-ish?)
  local items = {PRIVATE = {}, PUBLIC = {}, INTERFACE = {}}
  local cur = "PUBLIC"
  local seen_scope = false
  for i = from, #args do
    local a = args[i]
    if a == "PRIVATE" or a == "PUBLIC" or a == "INTERFACE" then cur = a; seen_scope = true
    elseif not seen_scope and (a == "SYSTEM" or a == "BEFORE" or a == "AFTER") then -- leading grouping hints only
    else items[cur][#items[cur]+1] = a end
  end
  return items
end
local function apply_scope(t, field_priv, field_pub, args, from)
  local items = scope_items(args, from)
  for _, x in ipairs(items.PRIVATE) do t[field_priv][#t[field_priv]+1] = tostring(x) end
  for _, x in ipairs(items.PUBLIC) do
    t[field_priv][#t[field_priv]+1] = tostring(x)
    if field_pub then t[field_pub][#t[field_pub]+1] = tostring(x) end
  end
  for _, x in ipairs(items.INTERFACE) do
    if field_pub then t[field_pub][#t[field_pub]+1] = tostring(x) end
  end
end
reg("target_include_directories", function(args)
  local t = targets[resolve_target(args[1])]; if not t then return end
  local _before = false
  for _i = 2, #args do
    local _a = args[_i]
    if _a == "PRIVATE" or _a == "PUBLIC" or _a == "INTERFACE" then break end
    if _a == "BEFORE" then _before = true elseif _a == "AFTER" then _before = false end
  end
  local items = scope_items(args, 2)
  local function _prepend(list, newitems)
    local out = {}
    for _, x in ipairs(newitems) do out[#out+1] = x end
    for _, x in ipairs(list) do out[#out+1] = x end
    return out
  end
  local function resolve_dirs(list, keep_inst)
    local out = {}
    local _fl = {}
    for _, x in ipairs(list) do
      local _xs = tostring(x)
      local _bi = _xs:match("^%$<BUILD_INTERFACE:(.*)>$")
      local _ii = _xs:match("^%$<INSTALL_INTERFACE:(.*)>$")
      if _bi ~= nil then
        for _, _pp in ipairs(list_of(_bi)) do _fl[#_fl+1] = _pp end
      elseif _ii ~= nil then
        -- drop install interface dirs at build time, but remember them
        -- for the installed export file (INTERFACE_INCLUDE_DIRECTORIES
        -- relative to the prefix).
        if keep_inst then
          t.includes_inst = t.includes_inst or {}
          for _, _pp in ipairs(list_of(_ii)) do t.includes_inst[#t.includes_inst+1] = _pp end
        end
      else
        for _, part in ipairs(list_of(_xs)) do _fl[#_fl+1] = part end
      end
    end
    list = _fl
    for _, x in ipairs(list) do
      local v = tostring(x)
      if v ~= "" and v:sub(1,1) ~= "/" and not v:find("$<", 1, true) and v:sub(1,2) ~= "-I" then
        v = cur_dir().src .. "/" .. v
      end
      out[#out+1] = v
    end
    return out
  end
  if _before then
    t.includes_priv = _prepend(t.includes_priv, resolve_dirs(items.PRIVATE))
    local _pub = resolve_dirs(items.PUBLIC, true)
    t.includes_priv = _prepend(t.includes_priv, _pub)
    t.includes_pub = _prepend(t.includes_pub, _pub)
    t.includes_pub = _prepend(t.includes_pub, resolve_dirs(items.INTERFACE, true))
  else
    for _, x in ipairs(resolve_dirs(items.PRIVATE)) do t.includes_priv[#t.includes_priv+1] = x end
    for _, x in ipairs(resolve_dirs(items.PUBLIC, true)) do t.includes_priv[#t.includes_priv+1] = x; t.includes_pub[#t.includes_pub+1] = x end
    for _, x in ipairs(resolve_dirs(items.INTERFACE, true)) do t.includes_pub[#t.includes_pub+1] = x end
  end
end)
reg("target_compile_definitions", function(args)
  local t = targets[resolve_target(args[1])]; if not t then return end
  local items = scope_items(args, 2)
  for _, x in ipairs(items.PRIVATE) do t.defs_priv[#t.defs_priv+1] = tostring(x) end
  for _, x in ipairs(items.PUBLIC) do t.defs_priv[#t.defs_priv+1] = tostring(x); t.defs_pub[#t.defs_pub+1] = tostring(x) end
  for _, x in ipairs(items.INTERFACE) do t.defs_pub[#t.defs_pub+1] = tostring(x) end
end)
reg("target_compile_options", function(args)
  local t = targets[resolve_target(args[1])]; if not t then return end
  apply_scope(t, "opts_priv", "opts_pub", args, 2)
end)
reg("target_link_options", function(args)
  local t = targets[resolve_target(args[1])]; if not t then return end
  local items = scope_items(args, 2)
  t.linkopts_pub = t.linkopts_pub or {}
  for _, x in ipairs(items.PRIVATE) do t.linkopts[#t.linkopts+1] = tostring(x) end
  for _, x in ipairs(items.PUBLIC) do t.linkopts[#t.linkopts+1] = tostring(x); t.linkopts_pub[#t.linkopts_pub+1] = tostring(x) end
  for _, x in ipairs(items.INTERFACE) do t.linkopts_pub[#t.linkopts_pub+1] = tostring(x) end
end)
reg("target_link_libraries", function(args)
  local t = targets[resolve_target(args[1])]
  if not t then return end
  t.link_libs_pub = t.link_libs_pub or {}
  -- plain signature: target_link_libraries(tgt lib...) and scoped PRIVATE/PUBLIC/INTERFACE, also debug/optimized/general keywords
  local cur = "PUBLIC"
  for i = 2, #args do
    local a = tostring(args[i])
    if a == "PRIVATE" or a == "PUBLIC" or a == "INTERFACE" then cur = a
    elseif a == "LINK_PUBLIC" then cur = "PUBLIC"
    elseif a == "LINK_PRIVATE" then cur = "PRIVATE"
    elseif a == "LINK_INTERFACE_LIBRARIES" then cur = "INTERFACE"
    elseif a == "debug" or a == "optimized" or a == "general" then -- ignore config qualifier, keep next lib
    elseif a == "$<LINK_ONLY>" then
    else
      for _, part in ipairs(split_top(a, ";")) do
        if cur ~= "INTERFACE" then t.link_libs[#t.link_libs+1] = part end
        if cur == "PUBLIC" or cur == "INTERFACE" then
          t.link_libs_pub[#t.link_libs_pub+1] = part
        end
      end
    end
  end
end)
reg("target_sources", function(args)
  local t = targets[resolve_target(args[1])]
  if not t then return end
  local items = scope_items(args, 2)
  -- Sources may carry genex from an indirection variable such as
  -- $<IF:$<BOOL:${HAS_SSE2}>,...sse..., ...ref...>. Expand here, at the
  -- point the source enters the target. add_library/add_executable
  -- sources arrive already expanded by the dispatcher; target_sources
  -- args keep ${} expanded but genex intact, so expand genex now.
  -- list_of must run before expansion: a genex can contain commas but
  -- never a bare semicolon, and expansion can yield a ; list.
  for _scope, col in pairs(items) do for _, x in ipairs(col) do for _, part in ipairs(list_of(tostring(x))) do
    if tostring(part):find("$<", 1, true) then
      local _exp = expand_all(tostring(part), t.name)
      local _parts = list_of(_exp)
      if #_parts == 1 and _parts[1] == part then
        -- expansion made no progress (unsupported genex): keep literal
      elseif #_parts > 0 then
        for _, _ep in ipairs(_parts) do
          if _scope == "INTERFACE" then
            t.iface_sources = t.iface_sources or {}
          else
            t.sources[#t.sources+1] = _ep
          end
        end
        if _scope == "INTERFACE" then
          for _, _ep in ipairs(_parts) do t.iface_sources[#t.iface_sources+1] = _ep end
        end
        part = nil
      end
    end
    if part ~= nil then
    local _to = tostring(part):match("^%$<TARGET_OBJECTS:(.+)>$")
    if _to then
      local _ot = targets[resolve_target(_to)]
      if _ot then t._from_obj = t._from_obj or {}; for _, _os in ipairs(_ot.sources or {}) do
        local _oss = tostring(_os)
        if _oss:sub(1,1) ~= "/" and _ot.dir_src and _oss:sub(1, #_ot.dir_src + 1) ~= _ot.dir_src .. "/" then _oss = _ot.dir_src .. "/" .. _oss end
        t._from_obj[_oss] = _ot.name
        t.sources[#t.sources+1] = _oss
      end end
    elseif _scope == "INTERFACE" then
      t.iface_sources = t.iface_sources or {}
      t.iface_sources[#t.iface_sources+1] = part
    else t.sources[#t.sources+1] = part end
    end
  end end end
end)
reg("target_link_directories", function(args)
  local t = targets[resolve_target(args[1])]; if not t then return end
  local items = scope_items(args, 2)
  for _, col in pairs(items) do for _, x in ipairs(col) do t.linkdirs[#t.linkdirs+1] = tostring(x) end end
end)
reg("target_compile_features", function(args)
  local tname = args[1]
  local t = tname and targets[resolve_target(tostring(tname))]
  if not t then return end
  local _scope = "PRIVATE"
  for i = 2, #args do
    local a = tostring(args[i])
    if a == "PRIVATE" or a == "PUBLIC" or a == "INTERFACE" then _scope = a
    else
      for _, part in ipairs(list_of(a)) do
        local ps = tostring(part)
        local lang, stdn = ps:match("^(c_std_)_(%d+)$")
        if not lang then lang, stdn = ps:match("^(cxx_std_)_(%d+)$"); if lang then lang = "CXX" end end
        if not lang then
          if ps:sub(1,6) == "c_std_" then lang = "C"; stdn = ps:sub(7)
          elseif ps:sub(1,8) == "cxx_std_" then lang = "CXX"; stdn = ps:sub(9) end
        end
        if lang and stdn and tonumber(stdn) then
          if _scope == "INTERFACE" then
            t.iface_compile_features = t.iface_compile_features or {}
            t.iface_compile_features[#t.iface_compile_features+1] = ps
          end
          if lang == "C" then
            if _scope ~= "INTERFACE" then
              if not t._feat_cstd or tonumber(stdn) > tonumber(t._feat_cstd) then t._feat_cstd = stdn end
              t.props.C_STANDARD_REQUIRED = "ON"
            end
            if _scope ~= "PRIVATE" then t.props.INTERFACE_C_STANDARD = stdn end
          else
            if _scope ~= "INTERFACE" then
              if not t._feat_cxxstd or tonumber(stdn) > tonumber(t._feat_cxxstd) then t._feat_cxxstd = stdn end
              t.props.CXX_STANDARD_REQUIRED = "ON"
            end
            if _scope ~= "PRIVATE" then t.props.INTERFACE_CXX_STANDARD = stdn end
          end
        end
      end
    end
  end
end)
reg("target_precompile_headers", function(args)
  local t = targets[resolve_target(args[1])]
  if not t then return end
  local items = scope_items(args, 2)
  local add = {}
  for _, scope in ipairs({"PRIVATE", "PUBLIC", "INTERFACE"}) do
    for _, x in ipairs(items[scope] or {}) do
      local sx = tostring(x)
      if sx ~= "" and sx:sub(1,1) ~= "/" and not sx:find("$<", 1, true) then sx = cur_dir().src .. "/" .. sx end
      add[#add+1] = sx
    end
  end
  if #add == 0 then return end
  local old = t.props.PRECOMPILE_HEADERS or ""
  if S._is_rope(old) then old = S._rope_flat(old) end
  if old == "" then t.props.PRECOMPILE_HEADERS = table.concat(add, ";")
  else t.props.PRECOMPILE_HEADERS = old .. ";" .. table.concat(add, ";") end
end)
reg("link_libraries", function(args)
  local d = cur_dir(); d.link_libs = d.link_libs or {}
  for _, a in ipairs(args) do d.link_libs[#d.link_libs+1] = tostring(a) end
  -- also record globally for targets created later? cmake applies to targets in dir; emit handles via dir info at target creation: store in scope var
  local cur = get_var("CMAKE_LINK_LIBRARIES") or ""
  set_var("CMAKE_LINK_LIBRARIES", cur == "" and table.concat(args, ";") or (cur .. ";" .. table.concat(args, ";")))
end)
reg("remove_definitions", function(args)
  -- remove matching -D tokens from directory defines (best effort)
  local d = cur_dir(); if not d.defines then return end
  local rem = {}
  for _, a in ipairs(args) do rem[tostring(a)] = true; rem["-D" .. tostring(a)] = true end
  local out = {}
  for _, x in ipairs(d.defines) do if not rem[tostring(x)] then out[#out+1] = x end end
  for i = #d.defines, 1, -1 do d.defines[i] = nil end
  for _, x in ipairs(out) do d.defines[#d.defines+1] = x end
end)
S._split_ws_args = function(args)
  local out = {}
  for _, a in ipairs(args) do
    local av = tostring(a)
    if not av:find("%s") then
      out[#out+1] = av
    else
      local cur, inq = "", false
      for i = 1, #av do
        local c = av:sub(i, i)
        if c == '"' then inq = not inq; cur = cur .. c
        elseif (c == " " or c == "\t") and not inq then
          if cur ~= "" then out[#out+1] = cur; cur = "" end
        else cur = cur .. c end
      end
      if cur ~= "" then out[#out+1] = cur end
    end
  end
  return out
end
reg("add_definitions", function(args)
  local d = cur_dir(); d.defines = d.defines or {}
  for _, a in ipairs(S._split_ws_args(args)) do d.defines[#d.defines+1] = a end
  local cur = get_var("CMAKE_C_FLAGS") or ""
  -- add_definitions affects compile line via directory defines; emit tracks per-dir
end)
reg("add_compile_definitions", function(args)
  local d = cur_dir(); d.defines = d.defines or {}
  for _, a in ipairs(args) do d.defines[#d.defines+1] = tostring(a) end
end)
reg("add_compile_options", function(args)
  local d = cur_dir(); d.compile_opts = d.compile_opts or {}
  for _, a in ipairs(args) do d.compile_opts[#d.compile_opts+1] = tostring(a) end
end)
reg("add_link_options", function(args)
  local d = cur_dir(); d.link_opts = d.link_opts or {}
  for _, a in ipairs(args) do d.link_opts[#d.link_opts+1] = tostring(a) end
end)
reg("include_directories", function(args)
  local d = cur_dir(); d.includes = d.includes or {}
  local _flat = {}
  for _, a in ipairs(args) do for _, part in ipairs(list_of(tostring(a))) do _flat[#_flat+1] = part end end
  args = _flat
  local _before = false
  local _newdirs = {}
  for _, a in ipairs(args) do
    if a == "BEFORE" then _before = true
    elseif a ~= "SYSTEM" and a ~= "AFTER" then
      local v = tostring(a)
      if v ~= "" and v:sub(1,1) ~= "/" and v:sub(1,2) ~= "-I" and not v:find("$<", 1, true) then
        v = (d.src or "") .. "/" .. v
      end
      _newdirs[#_newdirs+1] = v
    end
  end
  if _before then
    local _merged = {}
    for _, v in ipairs(_newdirs) do _merged[#_merged+1] = v end
    for _, v in ipairs(d.includes) do _merged[#_merged+1] = v end
    for i = #d.includes, 1, -1 do d.includes[i] = nil end
    for _, v in ipairs(_merged) do d.includes[#d.includes+1] = v end
  else
    for _, v in ipairs(_newdirs) do d.includes[#d.includes+1] = v end
  end
end)
reg("link_directories", function(args)
  local d = cur_dir(); d.linkdirs = d.linkdirs or {}
  for _, a in ipairs(args) do d.linkdirs[#d.linkdirs+1] = tostring(a) end
end)
reg("add_test", function(args)
  -- add_test(NAME n [WORKING_DIRECTORY dir] COMMAND cmd args...) or old form
  local name, command = nil, {}
  if args[1] == "NAME" then
    name = args[2]
    local i = 3
    while i <= #args do
      if args[i] == "WORKING_DIRECTORY" then i = i + 2
      elseif args[i] == "COMMAND" then i = i + 1; break
      elseif args[i] == "CONFIGURE_DEPENDS" then i = i + 1
      else break end
    end
    for j = i, #args do command[#command+1] = tostring(args[j]) end
  else
    name = args[1]
    for j = 2, #args do command[#command+1] = tostring(args[j]) end
  end
  tests_list[#tests_list+1] = {name = tostring(name), command = command, dir = cur_dir()}
end)
reg("source_group", function(args) end)
reg("export", function(args)
  -- export(TARGETS t... FILE f [NAMESPACE ns]): upstream writes a
  -- build-tree file that projects include() in-tree. Write plain
  -- add_library IMPORTED lines with name-based flags. No paths baked.
  -- export(PACKAGE name): accept silently.
  local file = nil; local tgts = {}; local mode = nil; local ns = ""
  for i, a in ipairs(args) do
    if a == "FILE" then file = args[i+1]
    elseif a == "TARGETS" then mode = "T"
    elseif a == "PACKAGE" then mode = "P"
    elseif a == "NAMESPACE" then mode = "N"
    elseif mode == "T" and a ~= "APPEND" then tgts[#tgts+1] = a
    elseif mode == "N" then ns = a; mode = "T" end
  end
  S.build_exports = S.build_exports or {}
  if file then S.build_exports[#S.build_exports+1] = {file = file, targets = tgts, namespace = ns} end
end)

-- ============ configure_file ============
substitute_config = function(text, at_only)
  -- ${VAR} and @VAR@ ; #cmakedefine / #cmakedefine01
  text = text:gsub("#cmakedefine01%s+([%w_]+)", function(name)
    local v = get_var(name)
    if truthy(v) then return "#define " .. name .. " 1" else return "#define " .. name .. " 0" end
  end)
  text = text:gsub("#cmakedefine%s+([%w_]+)([^\r\n]*)", function(name, rest)
    local v = get_var(name)
    if truthy(v) then
      rest = rest or ""
      rest = expand_vars(rest)
      if rest:match("^%s*$") then return "#define " .. name else return "#define " .. name .. rest end
    else return "/* #undef " .. name .. " */" end
  end)
  text = text:gsub("@PACKAGE_INIT@", "# cfake PACKAGE_INIT\nget_filename_component(PACKAGE_PREFIX_DIR \"\001LCDBG001/../../.." .. "\" ABSOLUTE)")
  if not at_only then text = expand_vars(text) end
  text = text:gsub("\001LCDBG001", "${CMAKE_CURRENT_LIST_DIR}")
  text = text:gsub("@([%w_]+)@", function(name) local v = get_var(name); if v == nil then return "" end; return tostring(v) end)
  return (text:gsub("\001", ";"))
end
reg("configure_file", function(args)
  local input, output = args[1], args[2]
  -- relative input/output resolve against the current directory (cmake rule)
  if input and input:sub(1,1) ~= "/" and not file_exists(input) then
    local cand = cur_dir().src .. "/" .. input
    if file_exists(cand) then input = cand end
  end
  if output and output:sub(1,1) ~= "/" then output = cur_dir().bin .. "/" .. output end
  local at_only = false; local copyonly = false; local nocolon = false
  for i = 3, #args do if args[i] == "@ONLY" then at_only = true elseif args[i] == "COPYONLY" then copyonly = true elseif args[i] == "NO_SOURCE_PERMISSIONS" then end end
  local data = read_all(input)
  if data == nil and input then
    -- ${CMAKE_ROOT}/Modules/... spellings (FindQt4 vendored files
    -- use capital Modules; cfake share is lowercase modules).
    local _alt = tostring(input):gsub("/Modules/", "/modules/")
    if _alt ~= input then data = read_all(_alt) end
    if data == nil then
      local _base = basename(tostring(input))
      local _cand = CFAKE_SHARE .. "/modules/" .. _base
      if file_exists(_cand) then data = read_all(_cand) end
    end
  end
  if data == nil then fatal("configure_file: cannot read input file: " .. tostring(input)) end
  local out_text = copyonly and data or substitute_config(data, at_only)
  -- ensure parent dir
  local od = dirname(output); if od ~= "." then mkdir_p2(od) end
  write_all(output, out_text)
  gen_headers[#gen_headers+1] = tostring(output)
end)

-- ============ find_* (blog5 semantics: probe + pkg-config, no fs scan) ============
local function probe_header(tc, headers)
  -- headers: semicolon list or single; code includes each
  local incs = {}
  for _, h in ipairs(list_of(headers)) do if h ~= "" then incs[#incs+1] = h end end
  local code = ""
  for _, h in ipairs(incs) do code = code .. "#include <" .. h .. ">\n" end
  code = code .. "int main(void){return 0;}\n"
  return repl.probe_compile(false, code, "")
end
local function probe_cxx_header(tc, headers)
  local code = ""
  for _, h in ipairs(list_of(headers)) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end
  code = code .. "int main(){return 0;}\n"
  return repl.probe_compile(true, code, "")
end
local function shell_quote_early(s)
  s = tostring(s)
  if s == "" then return "''" end
  if s:find("^[%w_@%+%=:,./%-]+$") then return s end
  if s:find('^[%w_@%+%=:,./%-"]+$') and s:find('"', 1, true) and (select(2, s:gsub('"', '"')) % 2 == 0) then return '"' .. s:gsub('"', '\\"') .. '"' end
  if not s:find("[\n\r\t]") then return "'" .. s:gsub("'", "'\\''") .. "'" end
  local parts = {}; local i = 1; local cur = ""
  local function _flush() if cur ~= "" then parts[#parts+1] = "'" .. cur:gsub("'", "'\\''") .. "'" end; cur = "" end
  while i <= #s do
    local c = s:sub(i, i)
    if c == "\n" then _flush(); parts[#parts+1] = "$'\\n'"; i = i + 1
    elseif c == "\r" then _flush(); parts[#parts+1] = "$'\\r'"; i = i + 1
    elseif c == "\t" then _flush(); parts[#parts+1] = "$'\\t'"; i = i + 1
    else cur = cur .. c; i = i + 1 end
  end
  _flush()
  if #parts == 0 then return "''" end
  return table.concat(parts, "")
end
shell_quote = shell_quote_early
S._pkg_cmake_exe = function()
  local v = get_var("PKG_CONFIG_EXECUTABLE")
  if v ~= nil then
    local sv = tostring(v)
    if sv ~= "" and not sv:match("%-NOTFOUND$") then return sv end
  end
  return ""
end
S._pkg_effective_exe = function()
  local v = S._pkg_cmake_exe()
  if v ~= "" then return v end
  local env = os.getenv("PKG_CONFIG")
  if env and env ~= "" then return env end
  if repl.get_pkg_config then return tostring(repl.get_pkg_config() or "") end
  return ""
end
S._pkg_cfg_sync = function()
  if repl.set_pkg_config then repl.set_pkg_config(S._pkg_cmake_exe()) end
end
__CFK_PKG_SYNC__ = function(args)
  S._pkg_cfg_sync()
  return repl.pkg_config(args)
end
__CFK_PKG_ASYNC__ = function(args)
  S._pkg_cfg_sync()
  return repl.pkg_config_async(args)
end
local _pkg_cache = {}
local function pkg_try(pkg)
  local key = "--cflags --libs " .. shell_quote(pkg)
  local hit = _pkg_cache[key]
  if hit ~= nil then
    if hit == false then return nil end
    if _is_future(hit) then
      local v = _materialize_future(hit)
      _pkg_cache[key] = v or false
      return v
    end
    return hit
  end
  if _async_enabled() then
    local f = _queue_future(__CFK_PKG_ASYNC__(key), "pkg")
    _pkg_cache[key] = f
    local v = _materialize_future(f)
    _pkg_cache[key] = v or false
    return v
  end
  S._probe_stats.pkg_sync = (S._probe_stats.pkg_sync or 0) + 1
  local out, rc = __CFK_PKG_SYNC__(key)
  if rc == 0 and out and out:match("%S") then _pkg_cache[key] = out; return out end
  _pkg_cache[key] = false
  return nil
end
-- Parallel variant: queue all names at once, wait in order. Used by
-- find_package fallback where the four spellings are independent.
local function pkg_try_all(names)
  if not _async_enabled() then
    for _, n in ipairs(names) do local v = pkg_try(n); if v then return v, n end end
    return nil, nil
  end
  local jobs = {}
  for i, n in ipairs(names) do
    local key = "--cflags --libs " .. shell_quote(n)
    local hit = _pkg_cache[key]
    if hit ~= nil and not _is_future(hit) then jobs[i] = hit
    else jobs[i] = __CFK_PKG_ASYNC__(key) end
  end
  for i, n in ipairs(names) do
    local v = jobs[i]
    if type(v) == "string" then if v ~= false and v ~= "" then return v, n end
    elseif v == false then -- cached miss
    else
      local out, rc = repl.job_wait(v)
      local val = (rc == 0 and out and out:match("%S")) and out or nil
      _pkg_cache["--cflags --libs " .. shell_quote(n)] = val or false
      if val then return val, n end
    end
  end
  return nil, nil
end
S._pkg_version = function(pkg)
  local key = "--modversion " .. shell_quote(pkg)
  local hit = _pkg_cache[key]
  if hit ~= nil then
    if hit == false then return nil end
    if _is_future(hit) then
      local v = _materialize_future(hit)
      _pkg_cache[key] = v or false
      return v
    end
    return hit
  end
  local out, rc = __CFK_PKG_SYNC__(key)
  if rc == 0 and out and out:match("%S") then
    local v = tostring(out):gsub("%s+$", ""):gsub("[\r\n]+", ";")
    _pkg_cache[key] = v
    return v
  end
  _pkg_cache[key] = false
  return nil
end
local function pkg_try_version(pkg, op, ver)
  S._probe_stats.pkg_sync = (S._probe_stats.pkg_sync or 0) + 1
  local out, rc = __CFK_PKG_SYNC__("--cflags --libs '" .. pkg .. " " .. op .. " " .. ver .. "'")
  if rc == 0 and out and out:match("%S") then return out end
  return nil
end

-- pkg-config module index for basic-mode name resolution.
-- One --list-all call per configure, cached in S._pc_index.
-- stem(name): drop leading "lib", drop trailing -<version> parts.
S._pc_stem = function(name)
  local n = name:gsub("^lib", "")
  n = n:gsub("%-%d+(%.%d+)*$", "")
  n = n:gsub("%-%d+$", "")
  return n
end
S._pc_index = function()
  if S._pc_index_cache then return S._pc_index_cache end
  local out, rc = __CFK_PKG_SYNC__("--list-all")
  local names = {}
  if out then
    for line in out:gmatch("[^\n]+") do
      local nm = line:match("^%s*([%w%+%._%-]+)%s")
      if nm then names[#names+1] = nm end
    end
  end
  S._pc_index_cache = names
  return names
end
-- Resolve a pkg-config module name for pkg in basic mode.
-- Rules in order: exact candidates, dash-digit, stem match,
-- alnum(stem) match, prefix match (longest first).
S._pc_resolve = function(pkg)
  local low = pkg:lower()
  local cands = {}
  local function addc(x)
    for _, y in ipairs(cands) do if y == x then return end end
    cands[#cands+1] = x
  end
  addc(pkg); addc(low); addc(low:gsub("_", "-"))
  local digits = low:match("%d+$")
  local nodigit = low:gsub("%d+$", "")
  if digits and nodigit ~= "" and nodigit ~= low then
    addc(nodigit .. "-" .. digits)
    addc(nodigit .. "-" .. digits .. ".0")
    addc(nodigit)
  end
  for _, n in ipairs(cands) do
    local v = pkg_try(n)
    if v then return v, n end
  end
  local idx = S._pc_index()
  local function stem_match(pred)
    local hits = {}
    for _, nm in ipairs(idx) do if pred(nm) then hits[#hits+1] = nm end end
    table.sort(hits)
    for _, nm in ipairs(hits) do
      local v = pkg_try(nm)
      if v then return v, nm end
    end
    return nil, nil
  end
  local v, nm = stem_match(function(x) return S._pc_stem(x) == low end)
  if v then return v, nm end
  local alnum_low = low:gsub("[^%w]", "")
  v, nm = stem_match(function(x) return S._pc_stem(x):gsub("[^%w]", "") == alnum_low end)
  if v then return v, nm end
  -- Prefix fallback: stem starts with pkg lower. Longest first.
  local hits = {}
  for _, x in ipairs(idx) do
    if S._pc_stem(x):sub(1, #low) == low and S._pc_stem(x) ~= low then hits[#hits+1] = x end
  end
  table.sort(hits, function(a, b) return #a > #b end)
  for _, x in ipairs(hits) do
    local vv = pkg_try(x)
    if vv then return vv, x end
  end
  return nil, nil
end

S.pkg_try = pkg_try
-- generic helpers used by modules
S.probe_compile = function(is_cxx, code) return repl.probe_compile(is_cxx, code, "") end
S.probe_link = function(is_cxx, code, libs) return repl.probe_link(is_cxx, code, libs) end
S.probe_flag = function(is_cxx, flag) return repl.probe_flag(is_cxx, flag) end
S.probe_header = probe_header
S.get_var = get_var; S.set_var = set_var; S.is_defined = is_defined
S.list_of = list_of; S.join_list = join_list; S.truthy = truthy
S.expand_vars = expand_vars; S.expand_all = expand_all; S.expand_args = expand_args

reg("execute_process", function(args, ctx)
  S._prof_counts.execs = S._prof_counts.execs + 1
  local command = {}; local outvar = nil; local errvar = nil; local rvvar = nil; local strip = false
  local workdir = nil; local echo = false
  local infile = nil; local outfile = nil
  local i = 1
  while i <= #args do
    local a = args[i]
    if a == "COMMAND" then i = i + 1
      local _qflags = (ctx and (ctx._qflags or ctx.qflags)) or nil
      while i <= #args and args[i] ~= "COMMAND" and args[i] ~= "OUTPUT_VARIABLE" and args[i] ~= "ERROR_VARIABLE" and args[i] ~= "RESULT_VARIABLE" and args[i] ~= "WORKING_DIRECTORY" and args[i] ~= "OUTPUT_STRIP_TRAILING_WHITESPACE" and args[i] ~= "ERROR_STRIP_TRAILING_WHITESPACE" and args[i] ~= "OUTPUT_QUIET" and args[i] ~= "ERROR_QUIET" and args[i] ~= "ECHO_OUTPUT_VARIABLE" and args[i] ~= "ECHO_ERROR_VARIABLE" and args[i] ~= "COMMAND_ECHO" and args[i] ~= "ENCODING" and args[i] ~= "TIMEOUT" and args[i] ~= "RESULTS_VARIABLE" and args[i] ~= "INPUT_FILE" and args[i] ~= "OUTPUT_FILE" and args[i] ~= "ERROR_FILE" do
        -- Preserve explicit quoted empty arguments (e.g. lua -e ""); only
        -- unquoted empty expansions vanish.
        if tostring(args[i]) ~= "" or (_qflags and _qflags[i]) then command[#command+1] = tostring(args[i]) end; i = i + 1
      end
    elseif a == "OUTPUT_VARIABLE" then outvar = args[i+1]; i = i + 2
    elseif a == "ERROR_VARIABLE" then errvar = args[i+1]; i = i + 2
    elseif a == "RESULT_VARIABLE" or a == "RESULTS_VARIABLE" then rvvar = args[i+1]; i = i + 2
    elseif a == "WORKING_DIRECTORY" then workdir = args[i+1]; i = i + 2
    elseif a == "INPUT_FILE" then infile = args[i+1]; i = i + 2
    elseif a == "OUTPUT_FILE" then outfile = args[i+1]; i = i + 2
    elseif a == "ERROR_FILE" then i = i + 2
    elseif a == "OUTPUT_STRIP_TRAILING_WHITESPACE" then strip = true; i = i + 1
    elseif a == "OUTPUT_QUIET" or a == "ERROR_QUIET" then i = i + 1
    else i = i + 1 end
  end
  if #command == 0 then return end
  local _exec_cmd = command
  do
    local _sc = script_mode_command(command)
    if _sc then
      if workdir and workdir ~= "" then _sc = "cd -- " .. shell_quote_early(tostring(workdir)) .. " && " .. _sc end
      _exec_cmd = {"sh", "-c", _sc}
    end
  end
  if workdir and workdir ~= "" then
    local _parts = {}
    for _, _a in ipairs(command) do _parts[#_parts+1] = shell_quote_early(tostring(_a)) end
    _exec_cmd = {"sh", "-c", "cd -- " .. shell_quote_early(tostring(workdir)) .. " && exec " .. table.concat(_parts, " ")}
  end
  if infile or outfile then
    local _line = nil
    if _exec_cmd[1] == "sh" and _exec_cmd[2] == "-c" then _line = _exec_cmd[3]
    else
      -- Multi-word first elements (COMPILER="ccache gcc -D..."):
      -- shell joins them raw so word splitting happens. Oracle
      -- execute_process does NOT split them (it fails ENOENT),
      -- but splitting matches user intent for ccache-wrapped
      -- compilers and is what every other launcher in cfake does.
      local _parts = {}
      for _, _a in ipairs(_exec_cmd) do
        local _as = tostring(_a)
        if _parts[1] == nil and _as:find("%s") then
          for _w in _as:gmatch("%S+") do _parts[#_parts+1] = shell_quote_early(_w) end
        else
          _parts[#_parts+1] = shell_quote_early(_as)
        end
      end
      _line = table.concat(_parts, " ")
    end
    if workdir and workdir ~= "" and not (_line:find("^cd ", 1, true)) then
      _line = "cd -- " .. shell_quote_early(tostring(workdir)) .. " && " .. _line
    end
    if infile then _line = _line .. " < " .. shell_quote_early(tostring(infile)) end
    if outfile then _line = _line .. " > " .. shell_quote_early(tostring(outfile)) end
    _exec_cmd = {"sh", "-c", _line}
  end
  local out, rc, errtxt = repl.execute(_exec_cmd)
  if strip and out then out = out:gsub("%s+$", "") end
  if strip and errtxt then errtxt = errtxt:gsub("%s+$", "") end
  if outvar then set_var(outvar, out or "") end
  if errvar then set_var(errvar, errtxt or "") end
  if rvvar then set_var(rvvar, tostring(rc or 0)) end
end)

-- check_* commands are implemented in modules (Check*.cmake) calling repl probes.
-- But scripts may call them without include() in old projects. Register direct fallbacks:
local function reg_check(name, fn) reg(name, fn) end
local function set_check_result(var, value)
  if var == nil or var == "" then return end
  -- Real check_* modules store results as CACHE INTERNAL variables, so
  -- they remain visible after the calling function returns.
  cache_vars[var] = value
  set_var(var, value)
  if #scopes > 1 then _scope_set(scopes[_scope_write_index()], var, value) end
end
-- Async probe submission. Each helper submits a job and returns a future
-- table; the caller stores it with set_check_result-style deferral.
-- Probe memo: identical (kind, code, extra) probes run once per
-- configure. Result var scope visibility otherwise resubmits the
-- same compile from every new caller scope chain (Qt link-flag
-- checks run per module). Memo holds the job userdata (async) or
-- a boolean (sync). job_wait is idempotent on a finished job.
S._probe_memo = S._probe_memo or {}
S._probe_memo_get = function(key)
  local v = S._probe_memo[key]
  if v ~= nil then S._probe_stats.memo = (S._probe_stats.memo or 0) + 1 end
  return v
end
local function _submit_compile(is_cxx, code, extra)
  local key = "c " .. (is_cxx and "1" or "0") .. " " .. (extra or "") .. " " .. tostring(code)
  local hit = S._probe_memo_get(key)
  if hit ~= nil then
    if type(hit) == "boolean" then return hit end
    return _queue_future(hit, "bool")
  end
  if _async_enabled() then
    S._probe_stats.async = S._probe_stats.async + 1
    local job = repl.probe_compile_async(is_cxx, code, extra or "")
    S._probe_memo[key] = job
    return _queue_future(job, "bool")
  end
  S._probe_stats.sync = S._probe_stats.sync + 1
  local r = repl.probe_compile(is_cxx, code, extra or "")
  S._probe_memo[key] = r and true or false
  return r
end
local function _submit_link(is_cxx, code, libs)
  local key = "l " .. (is_cxx and "1" or "0") .. " " .. (libs or "") .. " " .. tostring(code)
  local hit = S._probe_memo_get(key)
  if hit ~= nil then
    if type(hit) == "boolean" then return hit end
    return _queue_future(hit, "bool")
  end
  if _async_enabled() then
    S._probe_stats.async = S._probe_stats.async + 1
    local job = repl.probe_link_async(is_cxx, code, libs or "")
    S._probe_memo[key] = job
    return _queue_future(job, "bool")
  end
  S._probe_stats.sync = S._probe_stats.sync + 1
  local r = repl.probe_link(is_cxx, code, libs or "")
  S._probe_memo[key] = r and true or false
  return r
end
local function _submit_flag(is_cxx, flag)
  local key = "f " .. (is_cxx and "1" or "0") .. " " .. tostring(flag)
  local hit = S._probe_memo_get(key)
  if hit ~= nil then
    if type(hit) == "boolean" then return hit end
    return _queue_future(hit, "bool")
  end
  if _async_enabled() then
    S._probe_stats.async = S._probe_stats.async + 1
    local job = repl.probe_flag_async(is_cxx, flag)
    S._probe_memo[key] = job
    return _queue_future(job, "bool")
  end
  S._probe_stats.sync = S._probe_stats.sync + 1
  local r = repl.probe_flag(is_cxx, flag)
  S._probe_memo[key] = r and true or false
  return r
end
local function _materialize_all()
  local function sweep(tbl)
    if type(tbl) ~= "table" then return end
    for k, v in pairs(tbl) do
      if _is_future(v) then tbl[k] = _materialize_future(v) end
    end
  end
  sweep(cache_vars)
  if S.global_props then for _k, _v in pairs(S.global_props) do if S._is_rope(_v) then S.global_props[_k] = S._rope_flat(_v) end end end
  for _tn, _tt in pairs(targets) do if _tt.props then for _k, _v in pairs(_tt.props) do if S._is_rope(_v) then _tt.props[_k] = S._rope_flat(_v) end end end end
  for _, _dr in ipairs(dir_stack) do if _dr.dir_props then for _k, _v in pairs(_dr.dir_props) do if S._is_rope(_v) then _dr.dir_props[_k] = S._rope_flat(_v) end end end end
  for _, sc in ipairs(scopes) do for _k in pairs(sc._own) do local _v = sc[_k]; if _is_future(_v) then sc[_k] = _materialize_future(_v) end end end
  if repl.job_pending and repl.job_pending() > 0 then repl.job_drain() end
end
local function _defer_check(var, fut, outvar)
  if var == nil or var == "" then return end
  -- fut is either a future table or a plain boolean (sync fallback path).
  if type(fut) == "table" and rawget(fut, "__future") then
    fut.var = var
    fut.outvar = outvar
    cache_vars[var] = fut
    set_var(var, fut)
    if #scopes > 1 then _scope_set(scopes[_scope_write_index()], var, fut) end
  else
    set_check_result(var, fut and "1" or "")
    if outvar ~= nil and outvar ~= "" then set_var(tostring(outvar), "") end
  end
end
local function _check_outvar(args, first)
  for _i = first, #args do
    if args[_i] == "OUTPUT_VARIABLE" then return args[_i+1] end
  end
  return nil
end
reg_check("check_include_file", function(args)
  local header, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  local code = "#include <" .. tostring(header) .. ">\nint main(void){return 0;}\n"
  _defer_check(var, _submit_compile(false, code, ""))
  -- cmake sets var to 1 or empty; also HAVE_ style handled by script
end)
reg_check("check_include_files", function(args)
  local headers, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  local code = ""
  for _, h in ipairs(list_of(headers)) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end
  code = code .. "int main(void){return 0;}\n"
  _defer_check(var, _submit_compile(false, code, ""))
end)
local function _req_expand_target(_name, _parts, _seen)
  local _rt = targets[tostring(_name)]
  if _rt == nil then
    local _rn = resolve_target(_name)
    _rt = targets[_rn]
    if _rt == nil then
      for _k2, _v2 in pairs(targets) do if _v2.name == _rn then _rt = _v2; break end end
    end
  end
  if _rt == nil then return false end
  if _seen[_rt] then return true end
  _seen[_rt] = true
  local _loc = _rt.props.IMPORTED_LOCATION or ""
  if _loc ~= "" then _parts[#_parts+1] = '"' .. _loc .. '"'
  else
    local _iln = _rt.props.IMPORTED_LIBNAME or ""
    if _iln ~= "" then _parts[#_parts+1] = _iln end
  end
  local _iid = _rt.props.INTERFACE_INCLUDE_DIRECTORIES or ""
  if _iid ~= "" then for _, _x in ipairs(list_of(_iid)) do if tostring(_x) ~= "" then _parts[#_parts+1] = "-I" .. tostring(_x) end end end
  for _, _x in ipairs(_rt.includes_pub or {}) do _parts[#_parts+1] = "-I" .. tostring(_x) end
  local _iop = _rt.props.INTERFACE_COMPILE_OPTIONS or ""
  if _iop ~= "" then for _, _x in ipairs(list_of(_iop)) do if tostring(_x) ~= "" then _parts[#_parts+1] = tostring(_x) end end end
  local _icd = _rt.props.INTERFACE_COMPILE_DEFINITIONS or ""
  if _icd ~= "" then for _, _x in ipairs(list_of(_icd)) do if tostring(_x) ~= "" then _parts[#_parts+1] = tostring(_x) end end end
  local _ill = _rt.props.INTERFACE_LINK_LIBRARIES or ""
  if S._is_rope(_ill) then _ill = S._rope_flat(_ill) end
  local _libs = {}
  local _lsrc = (_rt.link_libs_pub and #_rt.link_libs_pub > 0) and _rt.link_libs_pub or (_rt.link_libs or {})
  for _, _x in ipairs(_lsrc) do _libs[#_libs+1] = tostring(_x) end
  if _ill == "" and #_libs > 0 then _ill = table.concat(_libs, ";") end
  if _ill ~= "" then
    for _, _x in ipairs(list_of(_ill)) do
      local _xs = tostring(_x)
      if _xs:find("::", 1, true) then
        if not _req_expand_target(_xs, _parts, _seen) then _parts[#_parts+1] = "-l" .. _xs:gsub("^.*::", ""):gsub("^lib", "") end
      else _parts[#_parts+1] = _xs end
    end
  end
  return true
end
local function req_extra()
  local parts = {}
  local libs = get_var("CMAKE_REQUIRED_LIBRARIES") or ""
  if libs ~= "" then for _, x in ipairs(list_of(libs)) do
    local _lb = tostring(x)
    if _lb ~= "" then
      if _lb:find("::", 1, true) then
        if not _req_expand_target(_lb, parts, {}) then parts[#parts+1] = "-l" .. _lb:gsub("^.*::", ""):gsub("^lib", "") end
      elseif _lb:sub(1,2) == "-l" and #_lb > 2 and _lb:sub(3,3) ~= "-" then parts[#parts+1] = _lb
      elseif _lb:sub(1,2) == "-L" or _lb:sub(1,1) == "/" or (_lb:sub(1,1) == "-" and _lb:sub(2,2) ~= "l") then parts[#parts+1] = _lb
      elseif _lb:sub(1,1) == "-" then
      else parts[#parts+1] = "-l" .. _lb end
    end
  end end
  local defs = get_var("CMAKE_REQUIRED_DEFINITIONS") or ""
  if defs ~= "" then for _, x in ipairs(list_of(defs)) do if tostring(x) ~= "" then parts[#parts+1] = tostring(x) end end end
  local incs = get_var("CMAKE_REQUIRED_INCLUDES") or ""
  if incs ~= "" then for _, x in ipairs(list_of(incs)) do if tostring(x) ~= "" then parts[#parts+1] = "-I" .. tostring(x) end end end
  local fl = get_var("CMAKE_REQUIRED_FLAGS") or ""
  if fl ~= "" then parts[#parts+1] = tostring(fl) end
  local lo = get_var("CMAKE_REQUIRED_LINK_OPTIONS") or ""
  if lo ~= "" then for _, x in ipairs(list_of(lo)) do if tostring(x) ~= "" then parts[#parts+1] = tostring(x) end end end
  return table.concat(parts, " ")
end
reg_check("check_function_exists", function(args)
  local func, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  -- Upstream CheckFunctionExists.c declares the function extern and links
  -- it; CMAKE_REQUIRED_INCLUDES only adds -I flags, it never includes the
  -- headers (and C23/ GCC 14 rejects an undeclared identifier outright).
  local code = "extern char " .. tostring(func) .. "(void);\nint main(void){ char (*p)(void) = " .. tostring(func) .. "; return p == (char (*)(void))0; }\n"
  _defer_check(var, _submit_link(false, code, req_extra()))
end)
reg_check("check_symbol_exists", function(args)
  local sym, header, var = args[1], args[2], args[3]
  if get_var(var) ~= nil then return end
  local code = ""
  local _tcflags = tostring(S.tc and S.tc.CFLAGS or "") .. " " .. tostring(S.tc and S.tc.CXXFLAGS or "") .. " " .. tostring(S.tc and S.tc.CPPFLAGS or "")
  if _tcflags:find("_GNU_SOURCE", 1, true) then code = code .. "#define _GNU_SOURCE 1\n" end
  if header and header ~= ""  then
    for _, h in ipairs(list_of(header)) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end
  end
  code = code .. "int main(void){ return (int)(long)" .. tostring(sym) .. "; }\n"
  if _async_enabled() then
    local _c2 = code:gsub("int main%(void%)", "int main()")
    local _f = _queue_future(repl.probe_link_async(false, code, req_extra()), "chain2", var)
    _f.job2 = repl.probe_link_async(true, _c2, req_extra())
    _defer_check(var, _f)
  else
    local ok = repl.probe_link(false, code, req_extra())
    if not ok then
      local _code2 = code:gsub("int main%(void%)", "int main()")
      ok = repl.probe_link(true, _code2, req_extra())
    end
    set_check_result(var, ok and "1" or "")
  end
end)
reg_check("check_library_exists", function(args)
  local lib, func, dirvar, var = args[1], args[2], args[3], args[4]
  if get_var(var) ~= nil then return end
  local code = "extern char " .. tostring(func) .. "(void);\nint main(void){ char (*p)(void) = " .. tostring(func) .. "; return p == (char (*)(void))0; }\n"
  local libs = ""
  if lib and tostring(lib) ~= "" then
    local l = tostring(lib)
    if l:sub(1,2) == "-l" and #l > 2 and l:sub(3,3) ~= "-" then libs = l
    elseif l:sub(1,2) == "-L" then libs = l
    elseif l:sub(1,1) == "/" or l:find("/", 1, true) then libs = '"' .. l .. '"'
    elseif l:sub(1,1) == "-" then libs = ""
    else libs = "-l" .. l end
  end
  local _extra = req_extra()
  local _all = libs .. (_extra ~= "" and (" " .. _extra) or "")
  if _async_enabled() then
    _defer_check(var, _queue_future(repl.probe_link_async(false, code, _all), "bool", var))
  else
    local ok = repl.probe_link(false, code, _all)
    if os.getenv("CFAKE_DEBUG_TARGETS") then io.stderr:write("DBG check_library_exists lib=" .. tostring(lib) .. " func=" .. tostring(func) .. " var=" .. tostring(var) .. " ok=" .. tostring(ok) .. " extra=[" .. _extra .. "]\n") end
    set_check_result(var, ok and "1" or "")
  end
end)
reg_check("check_variable_exists", function(args)
  -- check_variable_exists(<variable> <resultVar> [header files...])
  local var, resvar = args[1], args[2]
  if get_var(resvar) ~= nil then return end
  local code = "extern char " .. tostring(var) .. ";\nint main(void){ return (int)(long)&" .. tostring(var) .. "; }\n"
  _defer_check(resvar, _submit_link(false, code, req_extra()))
end)
S._submit_compiler_flag = function(is_cxx, flag, varname)
  local extra = req_extra()
  local parts = {}
  if extra ~= "" then parts[#parts+1] = extra end
  if varname and varname ~= "" then parts[#parts+1] = "-D" .. tostring(varname) end
  parts[#parts+1] = tostring(flag)
  return _submit_flag(is_cxx, table.concat(parts, " "))
end
reg_check("check_c_compiler_flag", function(args)
  local flag, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  _defer_check(var, S._submit_compiler_flag(false, tostring(flag), var))
end)
reg_check("check_cxx_compiler_flag", function(args)
  local flag, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  _defer_check(var, S._submit_compiler_flag(true, tostring(flag), var))
end)
reg_check("check_compiler_flag", function(args)
  local lang, flag, var = args[1], args[2], args[3]
  if get_var(var) ~= nil then return end
  local is_cxx = (tostring(lang):upper():find("CXX") ~= nil)
  _defer_check(var, S._submit_compiler_flag(is_cxx, tostring(flag), var))
end)
reg_check("check_c_source_compiles", function(args)
  local code, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  if os.getenv("CFAKE_DEBUG_DIRCHECK") and tostring(code):find("DIR") then io.stderr:write("DIRCHECK var=" .. tostring(var) .. " extra=[" .. req_extra() .. "]\ncode:\n" .. tostring(code) .. "\n---\n") end
  _defer_check(var, _submit_link(false, tostring(code), req_extra()), _check_outvar(args, 3))
end)
reg_check("check_include_file_cxx", function(args)
  local header, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  local code = "#include <" .. tostring(header) .. ">\nint main(){return 0;}\n"
  _defer_check(var, _submit_compile(true, code, ""))
end)
reg_check("check_include_files_cxx", function(args)
  local headers, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  local code = ""
  for _, h in ipairs(list_of(headers)) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end
  code = code .. "int main(){return 0;}\n"
  _defer_check(var, _submit_compile(true, code, ""))
end)
reg_check("check_cxx_symbol_exists", function(args)
  local sym, header, var = args[1], args[2], args[3]
  if get_var(var) ~= nil then return end
  local code = ""
  if header and header ~= ""  then
    for _, h in ipairs(list_of(header)) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end
  end
  code = code .. "int main(int argc, char** argv){ return (int)(long)" .. tostring(sym) .. "; }\n"
  _defer_check(var, _submit_link(true, code, req_extra()))
end)
reg_check("check_cxx_source_compiles", function(args)
  local code, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  _defer_check(var, _submit_link(true, tostring(code), req_extra()), _check_outvar(args, 3))
end)
reg_check("check_c_source_runs", function(args)
  -- NEVER run target binary under cross; natively compile-only (documented divergence)
  local code, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  _defer_check(var, _submit_compile(false, tostring(code), ""))
  if not S.warned_runs then S.warned_runs = true; io.stderr:write("cfake: warning: check_*_source_runs uses compile-only probe (cross-safe divergence)\n") end
end)
reg_check("check_cxx_source_runs", function(args)
  local code, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  _defer_check(var, _submit_compile(true, tostring(code), ""))
end)
reg_check("check_source_compiles", function(args)
  local lang, code, var = args[1], args[2], args[3]
  if get_var(var) ~= nil then return end
  local is_cxx = tostring(lang):upper():find("CXX") ~= nil
  _defer_check(var, _submit_link(is_cxx, tostring(code), req_extra()), _check_outvar(args, 4))
end)
reg_check("check_type_size", function(args)
  -- check_type_size(type var [BUILTIN_TYPES_ONLY] [LANGUAGE lang])
  local typ, var = args[1], args[2]
  if get_var(var) ~= nil then return end
  local is_cxx = false
  for i = 3, #args do if args[i] == "LANGUAGE" and args[i+1] and args[i+1]:upper():find("CXX") then is_cxx = true end end
  local _builtin_only = false
  for i = 3, #args do if args[i] == "BUILTIN_TYPES_ONLY" then _builtin_only = true end end
  local found = nil
  local function _hdr_prefix()
    local code = ""
    if not _builtin_only and not is_cxx then
      code = "#include <sys/types.h>\n#include <stdint.h>\n#include <stddef.h>\n"
    elseif not _builtin_only and is_cxx then
      code = "#include <cstdint>\n#include <cstddef>\n"
    end
    local _eif = get_var("CMAKE_EXTRA_INCLUDE_FILES") or ""
    if _eif ~= "" then for _, _h in ipairs(list_of(_eif)) do code = code .. "#include <" .. tostring(_h) .. ">\n" end end
    return code
  end
  local function _size_leq(mid)
    local code = _hdr_prefix()
    code = code .. "int arr[sizeof(" .. tostring(typ) .. ") <= " .. mid .. " ? 1 : -1];\n"
    code = code .. (is_cxx and "int main(){return 0;}\n" or "int main(void){return 0;}\n")
    return repl.probe_compile(is_cxx, code, req_extra())
  end
  local function _size_eq(n)
    local code = _hdr_prefix()
    code = code .. "int arr[sizeof(" .. tostring(typ) .. ") == " .. n .. " ? 1 : -1];\n"
    code = code .. (is_cxx and "int main(){return 0;}\n" or "int main(void){return 0;}\n")
    return repl.probe_compile(is_cxx, code, req_extra())
  end
  do
    -- Parallel path: probe every plausible size at once, then pick the
    -- smallest n with sizeof <= n. Falls back to the serial search when
    -- async is unavailable or the type needs no headers (builtin).
    local _cands = {1,2,4,8,16,32,64,128,256}
    local _leq = {}
    local _use_par = _async_enabled()
    if _use_par then
      local _jobs = {}
      local _extra = req_extra()
      for _, n in ipairs(_cands) do
        local code = _hdr_prefix()
        code = code .. "int arr[sizeof(" .. tostring(typ) .. ") <= " .. n .. " ? 1 : -1];\n"
        code = code .. (is_cxx and "int main(){return 0;}\n" or "int main(void){return 0;}\n")
        _jobs[n] = repl.probe_compile_async(is_cxx, code, _extra)
      end
      for _, n in ipairs(_cands) do
        local _o, _rc = repl.job_wait(_jobs[n])
        _leq[n] = (_rc == 0)
      end
      if _leq[256] then
        -- Exact size lies in (prev_false, first_true]. Binary-search it
        -- with serial <= probes (bracket width is small), then verify.
        local _prev = 0
        local _first = nil
        for _, n in ipairs(_cands) do
          if _leq[n] then _first = n; break end
          _prev = n
        end
        if _first then
          local lo, hi = _prev + 1, _first
          while lo < hi do
            local mid = math.floor((lo + hi) / 2)
            if _size_leq(mid) then hi = mid else lo = mid + 1 end
          end
          if _size_eq(lo) then found = lo end
        end
      end
    else
      local lo, hi = 1, 2048
      if _size_leq(hi) then
        while lo < hi do
          local mid = math.floor((lo + hi) / 2)
          if _size_leq(mid) then hi = mid else lo = mid + 1 end
        end
        if _size_eq(lo) then found = lo end
      end
    end
  end
  if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE check_type_size typ=" .. tostring(typ) .. " var=" .. tostring(var) .. " found=" .. tostring(found) .. "\n") end
  set_check_result(var, found and tostring(found) or "")
  set_check_result("HAVE_" .. tostring(var), found and "TRUE" or "FALSE")
  set_check_result(var .. "_COMPILED", found and "TRUE" or "FALSE")
  -- Upstream CheckTypeSize also produces <var>_CODE (preprocessor block)
  -- used by templates like curl_config.h.cmake via ${SIZEOF_X_CODE}.
  if found then set_check_result(var .. "_CODE", "#define " .. tostring(var) .. " " .. tostring(found))
  else set_check_result(var .. "_CODE", "/* #undef " .. tostring(var) .. " */") end
end)
reg_check("check_struct_has_member", function(args)
  local struct, member, header, var = args[1], args[2], args[3], args[4]
  if get_var(var) ~= nil then return end
  local lang = "C"
  local i = 5
  while i <= #args do
    if tostring(args[i]):upper() == "LANGUAGE" and args[i + 1] then
      lang = tostring(args[i + 1]):upper(); i = i + 2
    else i = i + 1 end
  end
  local code = ""
  if header then for _, h in ipairs(list_of(header)) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end end
  code = code .. "\nint main(void)\n{\n  (void)sizeof(((" .. tostring(struct) .. " *)0)->" .. tostring(member) .. ");\n  return 0;\n}\n"
  _defer_check(var, _submit_compile(lang == "CXX", code, req_extra()))
end)
reg_check("check_prototype_definition", function(args)
  -- check_prototype_definition(FUNCTION PROTOTYPE RETURN HEADER VAR)
  -- Compiles a definition using the expected prototype. A conflicting
  -- declaration in HEADER makes the compile fail.
  local fn, proto, ret, header, var = args[1], args[2], args[3], args[4], args[5]
  if var == nil then return end
  if get_var(var) ~= nil then return end
  local code = ""
  local _tcflags = tostring(S.tc and S.tc.CFLAGS or "") .. " " .. tostring(S.tc and S.tc.CXXFLAGS or "") .. " " .. tostring(S.tc and S.tc.CPPFLAGS or "")
  if _tcflags:find("_GNU_SOURCE", 1, true) then code = code .. "#define _GNU_SOURCE 1\n" end
  if header then
    for _, h in ipairs(list_of(tostring(header))) do if h ~= "" then code = code .. "#include <" .. h .. ">\n" end end
  end
  code = code .. "\n" .. tostring(proto) .. " { return " .. tostring(ret) .. "; }\nint main(void){ return 0; }\n"
  _defer_check(var, _submit_compile(false, code, req_extra()))
end)
reg_check("check_type_exists", function(args)
  -- check_type_exists(<type> <headers...> <resultVar>) -- libarchive spelling.
  -- Last arg is the result var; everything between type and it is headers.
  local typ, var = args[1], args[#args]
  if os.getenv("CFAKE_DEBUG_DIRCHECK") then io.stderr:write("TYPEEXISTS-ENTRY nargs=" .. #args .. " typ=[" .. tostring(typ) .. "] var=[" .. tostring(var) .. "] pre=[" .. tostring(get_var(var)) .. "]\n") end
  if get_var(var) ~= nil then return end
  if #args < 3 then set_check_result(var, ""); return end
  local code = ""
  for i = 2, #args - 1 do
    for _, h in ipairs(list_of(tostring(args[i]))) do
      if h ~= "" then code = code .. "#include <" .. h .. ">\n" end
    end
  end
  code = code .. "int main(void){ static " .. tostring(typ) .. " tmp; return (int)sizeof(tmp) == 0; }\n"
  if os.getenv("CFAKE_DEBUG_DIRCHECK") then io.stderr:write("TYPEEXISTS var=" .. tostring(var) .. " extra=[" .. req_extra() .. "] code=[" .. code .. "]\n") end
  _defer_check(var, _submit_compile(false, code, req_extra()))
end)
reg_check("test_big_endian", function(args)
  local var = args[1]
  if get_var(var) ~= nil then return end
  -- compile-time trick: __BYTE_ORDER__ if defined; else try both patterns via static assert on union
  local code = "#if defined(__BYTE_ORDER__) && defined(__ORDER_BIG_ENDIAN__)\n"
    .. "int arr[__BYTE_ORDER__ == __ORDER_BIG_ENDIAN__ ? 1 : -1];\n"
    .. "#elif defined(__BIG_ENDIAN__)\nint arr[1];\n"
    .. "#else\n"
    .. "union { unsigned int i; unsigned char c[4]; } u; int main(void){ u.i = 0x01020304; return u.c[0] == 1 ? 0 : 1; }\n"
    .. "#endif\nint main(void){return 0;}\n"
  local ok = repl.probe_compile(false, code, "")
  -- probe_compile success here only proves syntax; determine via predefined macros probe:
  local macro_ok = repl.probe_compile(false, "#if !defined(__BYTE_ORDER__)\n#error nope\n#endif\nint main(void){return 0;}\n", "")
  if macro_ok then
    local be = repl.probe_compile(false, "#if __BYTE_ORDER__ != __ORDER_BIG_ENDIAN__\n#error le\n#endif\nint main(void){return 0;}\n", "")
    set_var(var, be and "1" or "")
  else
    -- assume little endian (x86 host default) — document
    set_var(var, "")
  end
end)


-- Uppercase CHECK_* spellings and remaining check_* forms (LLVM uses CHECK_CXX_SOURCE_COMPILES etc.)
do
  local _alias_map = {
    CHECK_INCLUDE_FILE="check_include_file", CHECK_INCLUDE_FILES="check_include_files",
    CHECK_FUNCTION_EXISTS="check_function_exists", CHECK_SYMBOL_EXISTS="check_symbol_exists",
    CHECK_LIBRARY_EXISTS="check_library_exists", CHECK_VARIABLE_EXISTS="check_variable_exists",
    CHECK_C_COMPILER_FLAG="check_c_compiler_flag", CHECK_CXX_COMPILER_FLAG="check_cxx_compiler_flag",
    CHECK_COMPILER_FLAG="check_compiler_flag", CHECK_C_SOURCE_COMPILES="check_c_source_compiles",
    CHECK_CXX_SOURCE_COMPILES="check_cxx_source_compiles", CHECK_C_SOURCE_RUNS="check_c_source_runs",
    CHECK_CXX_SOURCE_RUNS="check_cxx_source_runs", CHECK_SOURCE_COMPILES="check_source_compiles",
    CHECK_TYPE_SIZE="check_type_size", CHECK_STRUCT_HAS_MEMBER="check_struct_has_member",
    CHECK_INCLUDE_FILE_CXX="check_include_file_cxx", CHECK_INCLUDE_FILES_CXX="check_include_files_cxx",
    CHECK_C_SYMBOL_EXISTS="check_symbol_exists", CHECK_CXX_SYMBOL_EXISTS="check_cxx_symbol_exists",
    CHECK_C_SOURCE_COMPILES2="check_c_source_compiles",
  }
  for _up, _low in pairs(_alias_map) do
    if commands[_low] and not commands[_up] then commands[_up] = commands[_low] end
  end
  -- check_c_source_compiles / check_c_source_runs may only exist lowercase; ensure C variants
  if not commands["check_c_source_compiles"] and commands["check_cxx_source_compiles"] then
    reg_check("check_c_source_compiles", function(args)
      local code, var = args[1], args[2]
      if get_var(var) ~= nil then return end
      _defer_check(var, _submit_compile(false, tostring(code), ""))
    end)
  end
  if not commands["check_c_source_runs"] then
    reg_check("check_c_source_runs", function(args)
      local code, var = args[1], args[2]
      if get_var(var) ~= nil then return end
      _defer_check(var, _submit_compile(false, tostring(code), ""))
    end)
  end
  if not commands["check_include_file_cxx"] then
    reg_check("check_include_file_cxx", function(args)
      local header, var = args[1], args[2]
      if get_var(var) ~= nil then return end
      _defer_check(var, _submit_compile(true, "#include <"..tostring(header)..">\nint main(){return 0;}\n", ""))
    end)
  end
  if not commands["check_include_files_cxx"] then
    reg_check("check_include_files_cxx", function(args)
      local headers, var = args[1], args[2]
      if get_var(var) ~= nil then return end
      local code=""; for _,h in ipairs(list_of(headers)) do if h~="" then code=code.."#include <"..h..">\n" end end; code=code.."int main(){return 0;}\n"
      _defer_check(var, _submit_compile(true, code, ""))
    end)
  end
  if not commands["check_cxx_symbol_exists"] then
    reg_check("check_cxx_symbol_exists", function(args)
      local sym, header, var = args[1], args[2], args[3]
      if get_var(var) ~= nil then return end
      local code=""; if header and header~="" then for _,h in ipairs(list_of(header)) do code=code.."#include <"..h..">\n" end end
      code=code.."int main(int argc, char** argv){ return (int)(long)"..tostring(sym).."; }\n"
      _defer_check(var, _submit_link(true, code, req_extra()))
    end)
  end
end

-- try_compile / try_run
reg("try_compile", function(args)
  local outvar = args[1]
  local code = nil; local is_cxx = false; local extra_parts = {}
  local srcdir_tc = nil
  local outvar2 = nil
  local i = 2
  local mode = nil
  while i <= #args do
    local a = args[i]
    if a == "SOURCE" then code = args[i+1]; mode = nil; i = i + 1
    elseif a == "SOURCES" then code = args[i+1] and read_all(args[i+1]); mode = nil; i = i + 1
    elseif a == "CMAKE_FLAGS" then mode = "cmakeflags"
    elseif a == "COMPILE_DEFINITIONS" then mode = "defs"
    elseif a == "LINK_LIBRARIES" or a == "LINK_OPTIONS" then mode = "libs"
    elseif a == "OUTPUT_VARIABLE" then outvar2 = args[i+1]; mode = nil; i = i + 1
    elseif a == "WORKING_DIRECTORY" or a == "LOG_DESCRIPTION" or a == "COPY_FILE" or a == "COPY_FILE_DIRECTORY" or a == "OUTPUT_FILE" then mode = nil; i = i + 1
    elseif a == "PROJECT" or a == "STATIC_LIBRARY" or a == "SHARED_LIBRARY" or a == "MODULE_LIBRARY" or a == "OBJECT_LIBRARY" or a == "EXECUTABLE" then mode = nil
    else
      if mode == "cmakeflags" then
        local av = tostring(a)
        local _special = av:match("^%-DCOMPILE_DEFINITIONS[^=]*=(.*)$") or av:match("^%-DLINK_LIBRARIES[^=]*=(.*)$") or av:match("^%-DINCLUDE_DIRECTORIES[^=]*=(.*)$")
        local _fv_name, _fv_val = av:match("^%-D([%w_]+)[^=]*=(.*)$")
        if _fv_name and (_fv_name == "CMAKE_C_FLAGS" or _fv_name == "CMAKE_CXX_FLAGS" or _fv_name == "CMAKE_EXE_LINKER_FLAGS" or _fv_name == "CMAKE_SHARED_LINKER_FLAGS" or _fv_name == "CMAKE_MODULE_LINKER_FLAGS" or _fv_name == "CMAKE_STATIC_LINKER_FLAGS") then
          for _tok in _fv_val:gmatch("%S+") do extra_parts[#extra_parts+1] = _tok end
        elseif _special ~= nil and av:match("^-D") then
          if av:find("COMPILE_DEFINITIONS", 1, true) then
            for _tok in _special:gmatch("%S+") do extra_parts[#extra_parts+1] = _tok end
          elseif av:find("LINK_LIBRARIES", 1, true) then
            for _, part in ipairs(list_of(_special)) do if part ~= "" then extra_parts[#extra_parts+1] = tostring(part):match("^%-") and part or ("-l" .. tostring(part):gsub("^lib", "")) end end
          else
            for _, part in ipairs(list_of(_special)) do if part ~= "" then extra_parts[#extra_parts+1] = "-I" .. part end end
          end
        elseif av:match("^-D") and not av:find("CMAKE_FLAGS", 1, true) then
          local body = av:sub(3)
          local eqpos = body:find("=", 1, true)
          if eqpos then
            local nm = body:sub(1, eqpos - 1):gsub(":.*$", "")
            local val = body:sub(eqpos + 1)
            extra_parts[#extra_parts+1] = "-D" .. nm .. "=" .. val
          else
            extra_parts[#extra_parts+1] = "-D" .. body:gsub(":.*$", "")
          end
        elseif av:find("LINK_LIBRARIES", 1, true) then
          local v = av:match("=(.*)$") or ""
          for _, part in ipairs(list_of(v)) do if part ~= "" then extra_parts[#extra_parts+1] = part:match("^%-") and part or ("-l" .. tostring(part):gsub("^lib", "")) end end
        elseif av:find("INCLUDE_DIRECTORIES", 1, true) then
          local v = av:match("=(.*)$") or ""
          for _, part in ipairs(list_of(v)) do if part ~= "" then extra_parts[#extra_parts+1] = "-I" .. part end end
        end
      elseif mode == "defs" then
        -- COMPILE_DEFINITIONS entries may be a whitespace-separated
        -- string of flags/definitions (LLVM passes "-m64 -fno-exceptions"
        -- this way). Split them and pass leading-dash tokens through as
        -- compiler flags like real CMake does.
        for _tok in tostring(a):gmatch("%S+") do
          if _tok:sub(1,1) == "-" then extra_parts[#extra_parts+1] = _tok
          else extra_parts[#extra_parts+1] = "-D" .. _tok end
        end
      elseif mode == "libs" then
        local av = tostring(a)
        if av == "" then -- empty expansion contributes nothing
        elseif av:sub(1,1) == "-" then extra_parts[#extra_parts+1] = av
        elseif av:sub(1,1) == "/" then extra_parts[#extra_parts+1] = '"' .. av .. '"'
        else extra_parts[#extra_parts+1] = "-l" .. av end
      end
    end
    i = i + 1
  end
  local _tc_file_is_asm = false
  if not code then
    local f = args[3]
    if f and (f:match("%.[cC]$") or f:match("%.cpp$") or f:match("%.cxx$") or f:match("%.cc$")) and file_exists(tostring(f)) then
      code = read_all(tostring(f))
      if tostring(f):match("%.cpp$") or tostring(f):match("%.cxx$") or tostring(f):match("%.cc$") then is_cxx = true end
    elseif f and (f:match("%.[sS]$") or f:match("%.asm$")) and file_exists(tostring(f)) then
      code = read_all(tostring(f))
      _tc_file_is_asm = true
    elseif f and file_exists(tostring(f) .. "/CMakeLists.txt") then
      srcdir_tc = tostring(f)
    else
      code = get_var(args[2] or "") or args[2] or "int main(void){return 0;}"
    end
  end
  local extra = table.concat(extra_parts, " ")
  local ok = false
  local _tc_cap, _tc_err = nil, nil
  if srcdir_tc then
    -- Project form: configure and build the subproject for real.
    -- Qt's binary_for_strip probe prints ###<path>### from a custom
    -- target and regex-extracts the library path. Probe-compiling
    -- loose sources cannot produce that output. Run cfake on the
    -- subdir in a scratch binary dir, build it, capture combined
    -- stdout and stderr.
    local _bin = args[2] and tostring(args[2]) ~= "" and tostring(args[2]) or ((cur_dir().bin or CFAKE_BUILDDIR) .. "/cfake-trycompile-proj")
    if _bin:sub(1,1) ~= "/" then _bin = (cur_dir().bin or CFAKE_BUILDDIR) .. "/" .. _bin end
    local _exe = CFAKE_EXE_PATH or "cfake"
    -- Forward -D defines from CMAKE_FLAGS to the sub-configure. The
    -- loose-source path folds them into extra_parts above. Without
    -- forwarding, project-form tests lose TEST_FUNC style defines
    -- and fail at compile time with a syntax error.
    local _fwd = {}
    for _fi = 1, #args do
      if args[_fi] == "CMAKE_FLAGS" then
        for _fj = _fi + 1, #args do
          local _fa = tostring(args[_fj] or "")
          if _fa == "OUTPUT_VARIABLE" or _fa == "COMPILE_DEFINITIONS" or _fa == "LINK_LIBRARIES" or _fa == "LINK_OPTIONS" or _fa == "WORKING_DIRECTORY" or _fa == "LOG_DESCRIPTION" then break end
          if _fa:sub(1, 2) == "-D" then _fwd[#_fwd+1] = _fa end
        end
        break
      end
    end
    local _fwds = ""
    for _, _fv in ipairs(_fwd) do _fwds = _fwds .. " " .. shell_quote_early(_fv) end
    local _cmd = "mkdir -p -- " .. shell_quote_early(_bin) .. " && cd -- " .. shell_quote_early(_bin) .. " && " .. shell_quote_early(_exe) .. _fwds .. " " .. shell_quote_early(srcdir_tc) .. " > cfake-tc-conf.out 2>&1 && make -j4 >> cfake-tc-conf.out 2>&1; _tcr=$?; cat cfake-tc-conf.out 2>/dev/null; echo cfake-tc-rc=$_tcr"
    local _out, _rc = repl.execute({"sh", "-c", _cmd})
    _tc_cap = _out or ""
    local _mrc = _tc_cap:match("cfake%-tc%-rc=(%d+)")
    ok = (_mrc == "0")
    if not _tc_cap:find("cfake%-tc%-rc=", 1) then ok = false end
  elseif _tc_file_is_asm then
    S._probe_stats.sync = S._probe_stats.sync + 1
    local _atype = tostring(get_var("CMAKE_TRY_COMPILE_TARGET_TYPE") or ""):upper()
    local _aextra = extra .. " -x assembler-with-cpp"
    if _atype == "STATIC_LIBRARY" or _atype == "OBJECT_LIBRARY" then
      ok = repl.probe_compile(false, tostring(code), _aextra)
    else
      ok = repl.probe_link(false, tostring(code), _aextra)
    end
  else
    if _async_enabled() then S._probe_stats.async = S._probe_stats.async + 1; local _o, _rc, _e = repl.job_wait(repl.probe_link_async(is_cxx, tostring(code), extra)); ok = (_rc == 0); _tc_cap = _o; _tc_err = _e
    else S._probe_stats.sync = S._probe_stats.sync + 1; ok = repl.probe_link(is_cxx, tostring(code), extra) end
  end
  set_var(outvar, ok and "TRUE" or "FALSE")
  -- Oracle CMake: try_compile result variables are written to the calling
  -- scope even inside function(). Mirror that with a parent-scope write.
  if #scopes > 1 then set_var(outvar, ok and "TRUE" or "FALSE", true) end
  if outvar2 then
    -- Capture combined stdout+stderr. Async jobs capture separately;
    -- stdout is empty for compiler diagnostics, so append stderr.
    local _cap = _tc_cap or ""
    if _cap == "" and _tc_err ~= nil and _tc_err ~= "" then _cap = _tc_err end
    set_var(outvar2, _cap)
    if #scopes > 1 then set_var(outvar2, _cap, true) end
  end
end)
reg("try_run", function(args)
  -- Native builds only: compile the single source file and run it.
  -- Cross builds refuse with a clear message (pass the expected result via -D).
  local run_var, compile_var = args[1], args[2]
  local cross = truthy(get_var("CMAKE_CROSSCOMPILING"))
  if cross then
    fatal("try_run refused when crosscompiling; pass the expected result explicitly (for example -DSTACK_DIRECTION=1 for mysql)")
  end
  local srcfile = nil
  local i = 3
  if args[i] == "SOURCE" or args[i] == "SOURCES" then
    srcfile = args[i+1]
    i = i + 2
  else
    srcfile = args[4]
    i = 5
  end
  if not srcfile or not file_exists(tostring(srcfile)) then
    if compile_var then set_var(compile_var, "FALSE") end
    if run_var then set_var(run_var, "FAILED_TO_RUN") end
    return
  end
  srcfile = tostring(srcfile)
  local tc = S.tc or {}
  local cc = tc.CC or "cc"
  local extra_parts = {}
  local extra_defs_parts = {}
  local extra_libs = {}
  local extra_opts = {}
  local runargs = {}
  local compile_out_var, run_out_var, run_stdout_var, run_stderr_var = nil, nil, nil, nil
  local copy_file = nil
  local workdir = nil
  local std_lang = nil
  local std_value = nil
  local extensions = nil
  local linker_lang = nil
  local known_keywords = {
    CMAKE_FLAGS=true, COMPILE_DEFINITIONS=true, LINK_LIBRARIES=true,
    LINK_OPTIONS=true, COMPILE_OUTPUT_VARIABLE=true, RUN_OUTPUT_VARIABLE=true,
    RUN_OUTPUT_STDOUT_VARIABLE=true, RUN_OUTPUT_STDERR_VARIABLE=true,
    WORKING_DIRECTORY=true, ARGS=true, COPY_FILE=true,
    C_STANDARD=true, C_STANDARD_REQUIRED=true, C_EXTENSIONS=true,
    CXX_STANDARD=true, CXX_STANDARD_REQUIRED=true, CXX_EXTENSIONS=true,
    LINKER_LANGUAGE=true, NO_CACHE=true, NO_LOG=true, OUTPUT_VARIABLE=true,
    LOG_DESCRIPTION=true, COPY_FILE_ERROR=true,
  }
  local mode = nil
  local function add_defs_from(tok)
    local ds = tostring(tok)
    if ds == "" then return end
    for part in ds:gmatch("[^;]+") do
      for w in part:gmatch("%S+") do
        if w:sub(1,1) == "-" then extra_defs_parts[#extra_defs_parts+1] = w
        else extra_defs_parts[#extra_defs_parts+1] = "-D" .. w end
      end
    end
  end
  while i <= #args do
    local a = tostring(args[i])
    if known_keywords[a] then
      mode = nil
      if a == "CMAKE_FLAGS" then mode = "cmakeflags"
      elseif a == "COMPILE_DEFINITIONS" then mode = "defs"
      elseif a == "LINK_LIBRARIES" then mode = "libs"
      elseif a == "LINK_OPTIONS" then mode = "linkopts"
      elseif a == "COMPILE_OUTPUT_VARIABLE" then compile_out_var = args[i+1]; i = i + 1
      elseif a == "RUN_OUTPUT_VARIABLE" then run_out_var = args[i+1]; i = i + 1
      elseif a == "RUN_OUTPUT_STDOUT_VARIABLE" then run_stdout_var = args[i+1]; i = i + 1
      elseif a == "RUN_OUTPUT_STDERR_VARIABLE" then run_stderr_var = args[i+1]; i = i + 1
      elseif a == "WORKING_DIRECTORY" then workdir = args[i+1]; i = i + 1
      elseif a == "ARGS" then mode = "runargs"
      elseif a == "COPY_FILE" then copy_file = args[i+1]; i = i + 1
      elseif a == "CXX_STANDARD" then std_lang = "CXX"; std_value = args[i+1]; i = i + 1
      elseif a == "CXX_STANDARD_REQUIRED" or a == "CXX_EXTENSIONS" then
        if a == "CXX_EXTENSIONS" then extensions = tostring(args[i+1]):upper() end
        i = i + 1
      elseif a == "C_STANDARD" then std_lang = "C"; std_value = args[i+1]; i = i + 1
      elseif a == "C_STANDARD_REQUIRED" or a == "C_EXTENSIONS" then
        if a == "C_EXTENSIONS" then extensions = tostring(args[i+1]):upper() end
        i = i + 1
      elseif a == "LINKER_LANGUAGE" then linker_lang = tostring(args[i+1]):upper(); i = i + 1
      elseif a == "NO_CACHE" or a == "NO_LOG" then
      elseif a == "OUTPUT_VARIABLE" or a == "COPY_FILE_ERROR" or a == "LOG_DESCRIPTION" then
        i = i + 1
      end
    elseif mode == "cmakeflags" then
      local av = a
      if av:match("^%-DCOMPILE_DEFINITIONS[^=]*=") or av:match("^%-DINCLUDE_DIRECTORIES[^=]*=") or av:match("^%-DLINK_LIBRARIES[^=]*=") then
        local val = av:match("=(.*)$") or ""
        if av:find("COMPILE_DEFINITIONS", 1, true) then
          add_defs_from(val)
        elseif av:find("LINK_LIBRARIES", 1, true) then
          for part in val:gmatch("[^;]+") do
            if part ~= "" then extra_libs[#extra_libs+1] = part:match("^%-") and part or ("-l" .. part:gsub("^lib", "")) end
          end
        elseif av:find("INCLUDE_DIRECTORIES", 1, true) then
          for part in val:gmatch("[^;]+") do if part ~= "" then extra_parts[#extra_parts+1] = "-I" .. part end end
        end
      elseif av:match("^%-DCMAKE_CXX_STANDARD=") then std_lang = "CXX"; std_value = av:match("=(.*)$")
      elseif av:match("^%-DCMAKE_CXX_EXTENSIONS=") then extensions = tostring(av:match("=(.*)$")):upper()
      elseif av:match("^%-DCMAKE_C_STANDARD=") then std_lang = "C"; std_value = av:match("=(.*)$")
      elseif av:match("^%-DCMAKE_C_EXTENSIONS=") then extensions = tostring(av:match("=(.*)$")):upper()
      elseif av:match("^%-DCMAKE_C_FLAGS=") or av:match("^%-DCMAKE_CXX_FLAGS=") or av:match("^%-DCMAKE_EXE_LINKER_FLAGS=") or av:match("^%-DCMAKE_SHARED_LINKER_FLAGS=") then
        local val = av:match("=(.*)$") or ""
        for tok in val:gmatch("%S+") do extra_parts[#extra_parts+1] = tok end
      elseif av ~= "" then
        if av:sub(1, 2) == "-D" then
          local body = av:sub(3)
          local eqpos = body:find("=", 1, true)
          if eqpos then
            local nm = body:sub(1, eqpos - 1):gsub(":.*$", "")
            extra_parts[#extra_parts+1] = "-D" .. nm .. "=" .. body:sub(eqpos + 1)
          else
            extra_parts[#extra_parts+1] = "-D" .. body:gsub(":.*$", "")
          end
        else
          extra_parts[#extra_parts+1] = av
        end
      end
    elseif mode == "defs" then
      add_defs_from(a)
    elseif mode == "libs" then
      if a ~= "" then
        for part in a:gmatch("[^;]+") do
          if part ~= "" then
            if part:sub(1, 1) == "-" or part:sub(1, 1) == "/" then extra_libs[#extra_libs+1] = part
            else extra_libs[#extra_libs+1] = "-l" .. part:gsub("^lib", "") end
          end
        end
      end
    elseif mode == "linkopts" then
      if a ~= "" then extra_opts[#extra_opts+1] = a end
    elseif mode == "runargs" then
      if a ~= "" then runargs[#runargs+1] = a end
    else
      if a ~= "" then runargs[#runargs+1] = a end
    end
    i = i + 1
  end
  local _isxx = srcfile:match("%.[cC][xX][xX]$") or srcfile:match("%.cpp$") or srcfile:match("%.cc$") or srcfile:match("%.cxx$") or srcfile:match("%.C$")
  if linker_lang == "C" then _isxx = nil elseif linker_lang == "CXX" or linker_lang == "C++" then _isxx = true end
  local _ccbin = _isxx and (tc.CXX or cc) or cc
  local _ccwords = {}
  for _w in tostring(_ccbin):gmatch("%S+") do _ccwords[#_ccwords+1] = _w end
  local _stdflag = ""
  if std_lang == nil then std_lang = _isxx and "CXX" or "C" end
  if std_value ~= nil and tostring(std_value):match("^%d+$") then
    local ext_on = (extensions ~= "OFF")
    local stdprefix
    if std_lang == "CXX" then stdprefix = ext_on and "gnu++" or "c++"
    else stdprefix = ext_on and "gnu" or "c" end
    _stdflag = " -std=" .. stdprefix .. tostring(std_value)
  end
  local function shq(s) return shell_quote(tostring(s)) end
  local parts = {}
  for _, w in ipairs(_ccwords) do parts[#parts+1] = shq(w) end
  if _stdflag ~= "" then parts[#parts+1] = _stdflag end
  for _, p in ipairs(extra_parts) do parts[#parts+1] = p end
  for _, p in ipairs(extra_defs_parts) do parts[#parts+1] = p end
  for _, p in ipairs(extra_libs) do parts[#parts+1] = p end
  for _, p in ipairs(extra_opts) do parts[#parts+1] = p end
  parts[#parts+1] = shq(srcfile)
  local tmpbase = CFAKE_BUILDDIR .. "/CMakeFiles/cfake-tryrun"
  local tmpbin = tmpbase .. "-bin"
  local comp_out_f = tmpbase .. "-cout"
  local run_out_f = tmpbase .. "-rout"
  local run_err_f = tmpbase .. "-rerr"
  parts[#parts+1] = "-o " .. shq(tmpbin)
  local cmdline = table.concat(parts, " ")
  local shellcmd = "mkdir -p -- " .. shq(dirname(tmpbin)) .. "; (" .. cmdline .. ") >" .. shq(comp_out_f) .. " 2>&1; echo __CF_RC=$?"
  local h = io.popen(shellcmd)
  local cout = h and h:read("*a") or ""
  if h then h:close() end
  local crc = tonumber(tostring(cout):match("__CF_RC=(%d+)%s*$")) or 1
  local comp_output = tostring(cout):gsub("__CF_RC=%d+%s*$", "")
  local compiled = (crc == 0) and file_exists(tmpbin)
  if compile_out_var then set_var(compile_out_var, comp_output); if #scopes > 1 then set_var(compile_out_var, comp_output, true) end end
  if compile_var then set_var(compile_var, compiled and "TRUE" or "FALSE"); if #scopes > 1 then set_var(compile_var, compiled and "TRUE" or "FALSE", true) end end
  if not compiled then
    if run_var then set_var(run_var, "FAILED_TO_RUN"); if #scopes > 1 then set_var(run_var, "FAILED_TO_RUN", true) end end
    if run_out_var then set_var(run_out_var, ""); if #scopes > 1 then set_var(run_out_var, "", true) end end
    if run_stdout_var then set_var(run_stdout_var, ""); if #scopes > 1 then set_var(run_stdout_var, "", true) end end
    if run_stderr_var then set_var(run_stderr_var, ""); if #scopes > 1 then set_var(run_stderr_var, "", true) end end
    local rh = io.popen("rm -f -- " .. shq(comp_out_f) .. " " .. shq(tmpbin)); if rh then rh:close() end
    return
  end
  local runparts = {}
  for _, a in ipairs(runargs) do runparts[#runparts+1] = shq(a) end
  local runcmd = shq(tmpbin) .. (#runparts > 0 and (" " .. table.concat(runparts, " ")) or "")
  local wd = workdir and tostring(workdir) or CFAKE_BUILDDIR
  local rshell = "mkdir -p -- " .. shq(dirname(run_out_f)) .. "; (cd -- " .. shq(wd) .. " && " .. runcmd .. ") >" .. shq(run_out_f) .. " 2>" .. shq(run_err_f) .. "; echo __CF_RC=$?"
  local rh = io.popen(rshell)
  local rout = rh and rh:read("*a") or ""
  if rh then rh:close() end
  local rc = tonumber(tostring(rout):match("__CF_RC=(%d+)%s*$")) or 1
  local function read_file_safe(path)
    local f = io.open(path, "r")
    if not f then return "" end
    local d = f:read("*a") or ""
    f:close()
    return d
  end
  local rstdout = read_file_safe(run_out_f)
  local rstderr = read_file_safe(run_err_f)
  local routcomb = rstdout .. rstderr
  if run_var then set_var(run_var, tostring(rc)); if #scopes > 1 then set_var(run_var, tostring(rc), true) end end
  if run_out_var then set_var(run_out_var, routcomb); if #scopes > 1 then set_var(run_out_var, routcomb, true) end end
  if run_stdout_var then set_var(run_stdout_var, rstdout); if #scopes > 1 then set_var(run_stdout_var, rstdout, true) end end
  if run_stderr_var then set_var(run_stderr_var, rstderr); if #scopes > 1 then set_var(run_stderr_var, rstderr, true) end end
  if copy_file and copy_file ~= "" then
    local cpcmd = "mkdir -p -- " .. shq(dirname(tostring(copy_file))) .. " && cp -f -- " .. shq(tmpbin) .. " " .. shq(tostring(copy_file))
    local ch = io.popen(cpcmd)
    if ch then ch:close() end
  end
  local rh2 = io.popen("rm -f -- " .. shq(tmpbin) .. " " .. shq(comp_out_f) .. " " .. shq(run_out_f) .. " " .. shq(run_err_f))
  if rh2 then rh2:close() end
end)

-- ============ parser ============
-- Parse a CMake file into nodes: {cmd=lower, args={raw strings with quotes decoded}, line}
-- Handles: # comments (outside quotes), bracket args [=[...]=], quoted args, escaped chars.
S._parse_cache = S._parse_cache or {}
local function parse_file(path)
  local _cached_nodes = S._parse_cache[path]
  if _cached_nodes ~= nil then return _cached_nodes end
  S._prof_counts.files_parsed = S._prof_counts.files_parsed + 1
  local data = read_all(path)
  if data == nil then if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write(debug.traceback("TRACE parsefail " .. tostring(path) .. "\n")) end; fatal("cannot read script: " .. tostring(path)) end
  local nodes = {}
  local i, n = 1, #data
  local line = 1
  local function peek(k) return data:sub(i + (k or 0), i + (k or 0)) end
  local function adv()
    local c = data:sub(i, i); if c == "\n" then line = line + 1 end; i = i + 1; return c
  end
  local function skip_ws_comments()
    while i <= n do
      local c = peek()
      if c == " " or c == "\t" or c == "\r" or c == "\n" then adv()
      elseif c == "#" then
        -- bracket comment #[=[ ... ]=]
        if peek(1) == "[" then
          local eq = data:match("^#%[(=*)%[", i)
          if eq ~= nil then
            local close = "]" .. eq .. "]"
            local j = data:find(close, i, true)
            if j then while i <= j + #close - 1 do adv() end else i = n + 1 end
          else while i <= n and peek() ~= "\n" do adv() end end
        else while i <= n and peek() ~= "\n" do adv() end end
      else break end
    end
  end
  local function parse_bracket_arg()
    -- assume peek()=='[' ; returns content or nil if not a bracket arg
    local start = i
    local eq = data:match("^%[(=*)%[", i)
    if eq == nil then return nil end
    local close = "]" .. eq .. "]"
    i = i + 1 + #eq + 1
    local j = data:find(close, i, true)
    if not j then fatal("unterminated bracket argument in " .. path) end
    local content = data:sub(i, j - 1)
    while i < j + #close do adv() end
    _ = start
    return content, true
  end
  local function parse_quoted()
    -- peek()=='"'
    adv()
    local parts = {}
    while i <= n do
      local c = peek()
      if c == "\\" then
        raw_parts[#raw_parts+1] = adv()
        if i <= n then raw_parts[#raw_parts+1] = adv() end
      elseif c == '"' then adv(); break
      elseif c == "\\" then
        adv(); local e = peek()
        if e == "\n" then adv()
        elseif e == "n" then parts[#parts+1] = "\n"; adv()
        elseif e == "t" then parts[#parts+1] = "\t"; adv()
        elseif e == "r" then parts[#parts+1] = "\r"; adv()
        elseif e == '"' then parts[#parts+1] = '"'; adv()
        elseif e == "\\" then parts[#parts+1] = "\\"; adv()
        elseif e == ";" then parts[#parts+1] = ";"; adv()
        elseif e == "$" then parts[#parts+1] = "\002"; adv()
        else parts[#parts+1] = e; adv() end
      else parts[#parts+1] = adv() end
    end
    return table.concat(parts, "")
  end
  local function parse_unquoted()
    local parts = {}
    while i <= n do
      local c = peek()
      if c == " " or c == "\t" or c == "\r" or c == "\n" or c == ")" or c == "(" or c == "#" then break end
      if c == "\\" then
        adv(); local e = peek()
        if e == " " then parts[#parts+1] = " "; adv()
        elseif e == ";" then parts[#parts+1] = "\001"; adv()
        elseif e == "(" then parts[#parts+1] = "("; adv()
        elseif e == ")" then parts[#parts+1] = ")"; adv()
        elseif e == "\\" then parts[#parts+1] = "\\"; adv()
        elseif e == "$" then parts[#parts+1] = "\002"; adv()
        else parts[#parts+1] = e; adv() end
      elseif c == '"' then
        -- embedded quoted segment inside unquoted arg (rare)
        local q = parse_quoted(); parts[#parts+1] = q
      else parts[#parts+1] = adv() end
    end
    return table.concat(parts, "")
  end
  while true do
    skip_ws_comments()
    if i > n then break end
    local start_line = line
    -- command name
    local name_parts = {}
    while i <= n do
      local c = peek()
      if c:match("[%w_]") then name_parts[#name_parts+1] = adv() else break end
    end
    if #name_parts == 0 then adv(); break end
    local cmd = table.concat(name_parts, "")
    skip_ws_comments()
    if peek() ~= "(" then fatal("expected '(' after command " .. cmd .. " in " .. path .. ":" .. start_line) end
    adv() -- (
    local args = {}
    local depth = 0
    -- collect raw invocation text until closing paren at depth 0 (quotes/brackets aware)
    local raw_parts = {}
    while i <= n do
      local c = peek()
      if c == '"' then
        -- copy quoted segment verbatim
        raw_parts[#raw_parts+1] = adv()
        while i <= n do
          local qc = peek()
          raw_parts[#raw_parts+1] = adv()
          if qc == "\\" then if i <= n then raw_parts[#raw_parts+1] = adv() end
          elseif qc == '"' then break end
        end
      elseif c == "[" and data:match("^%[(=*)%[", i) then
        local eq = data:match("^%[(=*)%[", i)
        local close = "]" .. eq .. "]"
        local j = data:find(close, i, true)
        if not j then fatal("unterminated bracket argument") end
        raw_parts[#raw_parts+1] = data:sub(i, j + #close - 1)
        while i < j + #close do adv() end
      elseif c == "#" then
        while i <= n and peek() ~= "\n" do adv() end
      elseif c == "$" and peek(1) == "<" then
        local _gdepth = 0
        while i <= n do
          local _gc = peek()
          raw_parts[#raw_parts+1] = adv()
          if _gc == "$" and peek() == "<" then _gdepth = _gdepth + 1
          elseif _gc == ">" then
            _gdepth = _gdepth - 1
            if _gdepth == 0 then break end
          end
        end
      elseif c == "(" then
        depth = depth + 1
        raw_parts[#raw_parts+1] = adv()
      elseif c == ")" then
        if depth == 0 then adv(); break end
        depth = depth - 1
        raw_parts[#raw_parts+1] = adv()
      elseif c == "\\" then
        raw_parts[#raw_parts+1] = adv()
        if i <= n then raw_parts[#raw_parts+1] = adv() end
      else
        raw_parts[#raw_parts+1] = adv()
      end
    end
    -- tokenise raw invocation text into args (paren tokens preserved for conditions)
    local raw = table.concat(raw_parts, "")
    local qflags = {}
    do
      local p2, n2 = 1, #raw
      local function pk(k) return raw:sub(p2 + (k or 0), p2 + (k or 0)) end
      while p2 <= n2 do
        while p2 <= n2 and pk():match("[%s]") do p2 = p2 + 1 end
        if p2 > n2 then break end
        local c = pk()
        if c == "(" then args[#args+1] = "("; p2 = p2 + 1
        elseif c == ")" then args[#args+1] = ")"; p2 = p2 + 1
        elseif c == '"' then
          p2 = p2 + 1
          local parts = {}
          while p2 <= n2 do
            local qc = pk()
            if qc == '"' then p2 = p2 + 1; break
            elseif qc == "\\" then
              p2 = p2 + 1
              local e = pk()
              if e == "\n" then -- line continuation: drop backslash+LF
              elseif e == "n" then parts[#parts+1] = "\n"
              elseif e == "t" then parts[#parts+1] = "\t"
              elseif e == "r" then parts[#parts+1] = "\r"
              elseif e == ";" then parts[#parts+1] = "\\;"
              elseif e == "$" then parts[#parts+1] = "\002"
              elseif e == "{" then
                -- Escaped dollar-brace (including ENV brace) must stay
                -- literal in this expansion pass.
                local _found = false
                for _pi = #parts, 1, -1 do
                  local _pv = parts[_pi]
                  if type(_pv) ~= "string" then break end
                  local _j = #_pv
                  local _dollar_at = nil
                  while _j >= 1 do
                    local _pc = _pv:sub(_j, _j)
                    if _pc == "$" then _dollar_at = _j; break
                    elseif not _pc:match("[%w_]") then break end
                    _j = _j - 1
                  end
                  if _dollar_at then
                    parts[_pi] = _pv:sub(1, _dollar_at - 1) .. "\002" .. _pv:sub(_dollar_at + 1)
                    _found = true
                    break
                  elseif _j >= 1 then break end
                end
                if _found then
                  parts[#parts+1] = "{"
                else
                  parts[#parts+1] = e
                end
              else parts[#parts+1] = e end
              p2 = p2 + 1
            else parts[#parts+1] = qc; p2 = p2 + 1 end
          end
          args[#args+1] = table.concat(parts, ""); qflags[#args] = true
        elseif c == "[" and raw:match("^%[(=*)%[", p2) then
          local eq = raw:match("^%[(=*)%[", p2)
          local close = "]" .. eq .. "]"
          local j = raw:find(close, p2, true)
          if not j then fatal("unterminated bracket argument") end
          local _bracket = raw:sub(p2 + 1 + #eq + 1, j - 1)
          -- bracket content verbatim: \; stays as escape marker.
          -- Bracket args never expand. Mark with "bracket" so the
          -- interpreter and the transpiler keep them literal.
          args[#args+1] = _bracket; qflags[#args] = "bracket"
          p2 = j + #close
        else
          local parts = {}
          local _gdepth2 = 0
          while p2 <= n2 do
            local cc = pk()
            if _gdepth2 == 0 and (cc:match("[%s]") or cc == "(" or cc == ")") then break end
            if _gdepth2 > 0 or (cc == "$" and pk(1) == "<") then
              if cc == "$" and pk(1) == "<" then _gdepth2 = _gdepth2 + 1; parts[#parts+1] = "$<"; p2 = p2 + 2
              elseif cc == ">" then _gdepth2 = _gdepth2 - 1; parts[#parts+1] = cc; p2 = p2 + 1
              else parts[#parts+1] = cc; p2 = p2 + 1 end
            elseif cc == "\\" then
              p2 = p2 + 1
              local e = pk()
              if e == " " then parts[#parts+1] = " "
              elseif e == ";" then parts[#parts+1] = "\001"
              elseif e == '"' then parts[#parts+1] = '"'
              elseif e == "\\" then parts[#parts+1] = "\\"
              elseif e == "(" then parts[#parts+1] = "("
              elseif e == ")" then parts[#parts+1] = ")"
              elseif e == "$" then parts[#parts+1] = "\002"
              elseif e == "{" then
                -- Escaped dollar-brace (including ENV brace) must stay
                -- literal in this expansion pass.
                local _found = false
                for _pi = #parts, 1, -1 do
                  local _pv = parts[_pi]
                  if type(_pv) ~= "string" then break end
                  local _j = #_pv
                  local _dollar_at = nil
                  while _j >= 1 do
                    local _pc = _pv:sub(_j, _j)
                    if _pc == "$" then _dollar_at = _j; break
                    elseif not _pc:match("[%w_]") then break end
                    _j = _j - 1
                  end
                  if _dollar_at then
                    parts[_pi] = _pv:sub(1, _dollar_at - 1) .. "\002" .. _pv:sub(_dollar_at + 1)
                    _found = true
                    break
                  elseif _j >= 1 then break end
                end
                if _found then
                  parts[#parts+1] = "{"
                else
                  parts[#parts+1] = e
                end
              else parts[#parts+1] = e end
              p2 = p2 + 1
            elseif cc == '"' then
              parts[#parts+1] = '"'
              p2 = p2 + 1
              while p2 <= n2 and pk() ~= '"' do
                if pk() == "\\" then p2 = p2 + 1; parts[#parts+1] = pk(); p2 = p2 + 1
                else parts[#parts+1] = pk(); p2 = p2 + 1 end
              end
              if p2 <= n2 then parts[#parts+1] = '"'; p2 = p2 + 1 end
            else parts[#parts+1] = cc; p2 = p2 + 1 end
          end
          local a = table.concat(parts, "")
          if a ~= "" then args[#args+1] = a end
        end
      end
    end
    nodes[#nodes+1] = {cmd = cmd:lower(), orig = cmd, args = args, qflags = qflags, line = start_line, file = path}
    if os.getenv("CFAKE_DEBUG_PARSE") then local _s=""; for _k,_v in ipairs(args) do _s=_s.." <"..tostring(_v)..">" end; io.stderr:write("NODE " .. cmd .. " @" .. start_line .. " nargs=" .. #args .. _s .. "\n") end
  end
  S._prof_counts.nodes = S._prof_counts.nodes + #nodes
  S._parse_cache[path] = nodes
  return nodes
end
S.parse_file = parse_file

-- execution engine over nodes with control flow
local function restore_protected(s)
  if type(s) ~= "string" then return s end
  if not s:find("\001", 1, true) and not s:find("\002", 1, true) then return s end
  return s:gsub("\001", ";"):gsub("\002", "$")
end
local function nesting_error(nd)
  error("CMake Error at " .. basename(tostring(nd.file)) .. ":" .. tostring(nd.line) .. " (" .. tostring(nd.orig) .. "):\n  Flow control statements are not properly nested.", 0)
end
-- End index cache. Each opener node index maps to its matching
-- closer index and, for if, its segment list. The parse shape
-- never changes at run time, so one build per node array lasts.
local _end_cache = {}
local _if_cache = {}
local function _find_end(nodes, i, hi, open_cmd, close_cmd)
  local _c = _end_cache[nodes]
  if not _c then _c = {}; _end_cache[nodes] = _c end
  local _k = i .. ":" .. open_cmd
  local _hit = _c[_k]
  if _hit ~= nil then return _hit end
  local depth = 0; local j = i + 1; local end_idx = nil
  local _bdepth = 0
  while j <= hi do
    local c = nodes[j].cmd
    if c == "block" then _bdepth = _bdepth + 1
    elseif c == "endblock" and _bdepth > 0 then _bdepth = _bdepth - 1
    elseif c == open_cmd then depth = depth + 1
    elseif c == close_cmd then
      if depth == 0 and _bdepth > 0 then nesting_error(nodes[j]) end
      if depth == 0 then end_idx = j; break else depth = depth - 1 end
    end
    j = j + 1
  end
  _c[_k] = end_idx or false
  return end_idx
end
local function _find_if(nodes, i, hi)
  local _c = _if_cache[nodes]
  if not _c then _c = {}; _if_cache[nodes] = _c end
  local _hit = _c[i]
  if _hit then return _hit.endif_idx, _hit.segs end
  local node = nodes[i]
  local cur_cond = node.args
  local cur_qflags = node.qflags
  local cur_node = node
  local seen_else = false
  local cur_start = i + 1
  local depth = 0; local j = i + 1
  local endif_idx = nil
  local segs = {}
  local bdepth = 0
  while j <= hi do
    local c = nodes[j].cmd
    if c == "block" then bdepth = bdepth + 1
    elseif c == "endblock" and bdepth > 0 then bdepth = bdepth - 1
    elseif depth == 0 and bdepth > 0 and (c == "elseif" or c == "else" or c == "endif") then
      nesting_error(nodes[j])
    elseif c == "if" then depth = depth + 1
    elseif c == "endif" then
      if depth == 0 then endif_idx = j; segs[#segs+1] = {cond = cur_cond, qflags = cur_qflags, node = cur_node, lo = cur_start, hi = j - 1}; break
      else depth = depth - 1 end
    elseif depth == 0 and (c == "elseif" or c == "else") then
      if seen_else then
        error("CMake Error at " .. basename(tostring(nodes[j].file)) .. ":" .. tostring(nodes[j].line) .. " (" .. tostring(nodes[j].orig) .. "):\n  Flow control statements are not properly nested.", 0)
      end
      if c == "else" then seen_else = true end
      segs[#segs+1] = {cond = cur_cond, qflags = cur_qflags, node = cur_node, lo = cur_start, hi = j - 1}
      cur_cond = (c == "else") and "else" or nodes[j].args
      cur_qflags = (c == "else") and nil or nodes[j].qflags
      cur_node = nodes[j]
      cur_start = j + 1
    end
    j = j + 1
  end
  if endif_idx then _c[i] = {endif_idx = endif_idx, segs = segs} end
  return endif_idx, segs
end
local function _find_block_end(nodes, i, hi)
  local _c = _end_cache[nodes]
  if not _c then _c = {}; _end_cache[nodes] = _c end
  local _key = i .. ":block"
  local _hit = _c[_key]
  if _hit ~= nil then return _hit end
  local _openers = {if_=true, foreach_=true, while_=true, function_=true, macro_=true}
  local _closers = {endif_=true, endforeach_=true, endwhile_=true, endfunction_=true, endmacro_=true}
  local depth = 0; local j = i + 1; local end_idx = nil
  local _odepth = 0
  while j <= hi do
    local _cc = nodes[j].cmd
    if _cc == "block" then depth = depth + 1
    elseif _cc == "endblock" then
      if depth == 0 then
        if _odepth > 0 then nesting_error(nodes[j]) end
        end_idx = j; break
      else depth = depth - 1 end
    elseif _openers[_cc .. "_"] then _odepth = _odepth + 1
    elseif _closers[_cc .. "_"] then
      if _odepth == 0 then nesting_error(nodes[j]) end
      _odepth = _odepth - 1
    end
    j = j + 1
  end
  _c[_key] = end_idx or false
  return end_idx
end

do
-- ===== Transpiler (Step 2) =====
-- Converts parsed nodes to a Lua chunk. The chunk runs with chunk locals
-- as upvalues (commands, functions, scopes, set_var, get_var, eval_condition,
-- expand helpers). Control flow becomes native Lua. Regular commands go
-- through __dispatch, which mirrors executor expansion and error handling.
-- Unsupported shapes (block SCOPE_FOR/POLICY/FUNCTIONS nuances beyond the
-- common form, ZIP_LISTS) bail by returning nil; caller falls back to the
-- interpreter for the whole file. Set CFAKE_TRANSPILE=0 to disable.
local _transpile_cache = {}
local _transpile_stats = {hit=0, miss=0, bail=0}
S._transpile_stats = _transpile_stats
S._mem_tables = {targets = targets, cache_vars = cache_vars, customs = customs, installs = installs, functions = functions, transpile = _transpile_cache, deferred_fn = function() return deferred_calls end}
S._inline_stats = {cond = 0, dispatch = 0}
local function _ts_lua_str(x)
  return string.format("%q", tostring(x))
end
local function _ts_expr(text, quoted, raw_ok)
  -- Build a Lua expression evaluating to the expanded token string.
  -- Plain runs become literals. ${name} becomes __get(name-expr).
  -- $ENV{name} becomes __env(name-expr). \002 restores to $.
  local parts = {}
  local pos = 1
  local n = #text
  while pos <= n do
    local a = text:find("${", pos, true)
    local ea = text:find("$ENV{", pos, true)
    local ca = text:find("$CACHE{", pos, true)
    local p2, is_env, is_cache
    if a and ea and ea < a then p2, is_env = ea, true
    elseif a then p2 = a
    elseif ea then p2, is_env = ea, true
    end
    if ca and (p2 == nil or ca < p2) then p2, is_env, is_cache = ca, false, true end
    if not p2 then
      parts[#parts+1] = _ts_lua_str(restore_protected(text:sub(pos)))
      break
    end
    if p2 > pos then parts[#parts+1] = _ts_lua_str(restore_protected(text:sub(pos, p2 - 1))) end
    local name_start = p2 + (is_env and 5 or (is_cache and 7 or 2))
    local depth = 1
    local j = name_start
    while j <= n and depth > 0 do
      local two = text:sub(j, j + 1)
      if two == "${" then depth = depth + 1; j = j + 2
      elseif text:sub(j, j) == "}" then depth = depth - 1; j = j + 1
      else j = j + 1 end
    end
    if depth ~= 0 then
      parts[#parts+1] = _ts_lua_str(restore_protected(text:sub(p2)))
      break
    end
    local inner = text:sub(name_start, j - 2)
    local inner_expr = _ts_expr(inner, false)
    if is_env then
      parts[#parts+1] = "__env(" .. inner_expr .. ")"
    elseif is_cache then
      parts[#parts+1] = "__cacheget(" .. inner_expr .. ")"
    elseif raw_ok and #parts == 0 and j == n + 1 and inner:match("^[%w_]+$") then
      -- whole token is one plain ${name}: keep rope nodes intact
      parts[#parts+1] = "__getraw(" .. inner_expr .. ")"
    else
      parts[#parts+1] = "__get(" .. inner_expr .. ")"
    end
    pos = j
  end
  if #parts == 0 then return '""' end
  local joined = "(" .. table.concat(parts, " .. ") .. ")"
  return joined
end
local function _ts_split_expr(text, quoted, raw_ok)
  if quoted == "bracket" then
    return "__q(" .. _ts_lua_str(text) .. ")"
  end
  local e = _ts_expr(text, quoted, raw_ok)
  if quoted then
    return "__q(" .. e .. ")"
  end
  return "__split(" .. e .. ")"
end
local function _ts_args_expr(args, qflags, node)
  local items = {}
  for idx = 1, #args do
    local quoted = qflags and qflags[idx] or false
    items[#items+1] = _ts_split_expr(tostring(args[idx]), quoted, node and node.cmd == "string")
  end
  return "{" .. table.concat(items, ",") .. "}"
end
local function _ts_cond_expr(args, qflags, node)
  return "__cond(" .. _ts_args_expr(args, qflags, node) .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ")"
end

local function _range_mentions_match(nodes, lo, hi)
  if nodes == nil or lo == nil or hi == nil then return false end
  for _ni = lo, hi do
    local _nd = nodes[_ni]
    if _nd and _nd.args then
      for _, _at in ipairs(_nd.args) do
        if tostring(_at):find("CMAKE_MATCH", 1, true) then return true end
      end
    end
  end
  return false
end
local _ts_inl_emit = (function()
local function _ts_single_value_expr(node, idx)
  -- expanded string expr for one arg when it is a plain literal or
  -- one whole ${...} / $ENV{...} expansion with no genex wrapper
  local text = tostring(node.args[idx] or "")
  local quoted = node.qflags and node.qflags[idx] or false
  if quoted == "bracket" then return _ts_lua_str(text), "bracket" end
  return _ts_expr(text, quoted), quoted
end
local function _ts_is_simple_name(text)
  return text:match("^[A-Za-z0-9_]+$") ~= nil
end
local function _ts_plain_literal(node, idx)
  local text = tostring(node.args[idx] or "")
  local quoted = node.qflags and node.qflags[idx] or false
  if quoted == "bracket" then return nil end
  if text:find("${", 1, true) or text:find("$ENV{", 1, true) or text:find("$CACHE{", 1, true) or text:find("$<", 1, true) then return nil end
  return text, quoted
end
local _TS_GUARD_OPS = {TARGET=true, DEFINED=true, COMMAND=true, EXISTS=true, POLICY=true, TEST=true, IS_DIRECTORY=true, IS_ABSOLUTE=true, IS_SYMLINK=true, IS_READABLE=true, IS_WRITABLE=true, IS_EXECUTABLE=true}
local _TS_BINOPS = {STREQUAL=true, STRLESS=true, STRGREATER=true, STRLESS_EQUAL=true, STRGREATER_EQUAL=true, EQUAL=true, LESS=true, GREATER=true, LESS_EQUAL=true, GREATER_EQUAL=true, MATCHES=true}
local function _ts_cond_inline_expr(cond_args, cond_qflags, node, cap_ref)
  if #cond_args == 0 then return nil end
  -- Unquoted whole-ref ${VAR} operands inline behind a runtime
  -- guard. Interpreter expansion splits such values into tokens;
  -- the guard falls back to __cond unless the value is one token.
  local _guards = {}
  for i = 1, #cond_args do
    local t0 = tostring(cond_args[i] or "")
    if t0:find("${", 1, true) and not (cond_qflags and cond_qflags[i]) then
      local _vn = t0:match("^%${([%w_]+)}$")
      if _vn == nil then return nil end
      _guards[#_guards+1] = "__inl[\"cond_op_ok\"](\"" .. _vn .. "\")"
    end
  end
  for i = 1, #cond_args do
    if cond_qflags and cond_qflags[i] == "bracket" then return nil end
  end
  local function tok(i) return tostring(cond_args[i] or "") end
  local function qflag(i) return cond_qflags and cond_qflags[i] or false end
  local function plain(i)
    local t = tok(i)
    if qflag(i) then return nil end
    if t:find("${", 1, true) or t:find("$ENV{", 1, true) or t:find("$<", 1, true) then return nil end
    return t
  end
  local function operand(i)
    local t = tok(i)
    local q = qflag(i)
    if q == "bracket" then return nil end
    if t:find("$<", 1, true) then return nil end
    if q then
      if t:find("${", 1, true) or t:find("$ENV{", 1, true) then
        return _ts_expr(t, true) .. ", true"
      end
      return _ts_lua_str(t) .. ", true"
    end
    if t:find("${", 1, true) or t:find("$ENV{", 1, true) then
      return _ts_expr(t, false) .. ", false"
    end
    return _ts_lua_str(t) .. ", false"
  end
  local function primary(i)
    local t = tok(i)
    local up = t:upper()
    if not qflag(i) and _TS_GUARD_OPS[up] then return nil end
    if not qflag(i) and (up == "NOT" or up == "AND" or up == "OR" or t == "(" or t == ")") then return nil end
    if not qflag(i) and up == "BOOL" then return nil end
    return operand(i)
  end
  -- forms: [NOT] primary [binop primary] [(AND|OR) [NOT] primary [binop primary]]*
  local parts = {}
  local i = 1
  local ntoks = #cond_args
  while i <= ntoks do
    local negate = false
    if not qflag(i) and tok(i):upper() == "NOT" then
      if i + 1 > ntoks then return nil end
      local nx = tok(i + 1):upper()
      if not qflag(i + 1) and (_TS_GUARD_OPS[nx] or nx == "NOT" or nx == "AND" or nx == "OR") then return nil end
      if tok(i + 1) == "(" then return nil end
      negate = true
      i = i + 1
    end
    local left_op = primary(i)
    if not left_op then return nil end
    local term = nil
    local _binop = nil
    if i + 1 <= ntoks and not qflag(i + 1) and _TS_BINOPS[tok(i + 1):upper()] then
      _binop = tok(i + 1):upper()
      if i + 2 > ntoks then return nil end
      local right_op = primary(i + 2)
      if not right_op then return nil end
      if _binop == "MATCHES" then
        local _rval = right_op
        if _rval:sub(-6) == ", true" then _rval = _rval:sub(1, -7) elseif _rval:sub(-7) == ", false" then _rval = _rval:sub(1, -8) end
        term = "__inl[\"matches\"]( " .. left_op .. ", " .. _rval .. ", " .. (cap_ref and "true" or "false") .. ")"
      else
        term = "__inl[\"cond_bin\"](\"" .. _binop .. "\", " .. left_op .. ", " .. right_op .. ")"
      end
      i = i + 3
    else
      if i + 1 <= ntoks and not qflag(i + 1) then
        local nx2 = tok(i + 1):upper()
        if nx2 ~= "AND" and nx2 ~= "OR" then return nil end
      end
      term = "__inl[\"truthy\"](" .. left_op .. ")"
      i = i + 1
    end
    if negate then term = "(not " .. term .. ")" end
    parts[#parts+1] = term
    if i > ntoks then break end
    if not qflag(i) and (tok(i):upper() == "AND" or tok(i):upper() == "OR") then
      parts[#parts+1] = tok(i):lower()
      i = i + 1
      if i > ntoks then return nil end
    else
      return nil
    end
  end
  if #parts == 0 then return nil end
  local _expr = "(" .. table.concat(parts, " ") .. ")"
  if #_guards > 0 then
    if node == nil then return nil end
    return "((" .. table.concat(_guards, " and ") .. ") and " .. _expr .. " or " .. _ts_cond_expr(cond_args, cond_qflags, node) .. ")"
  end
  return _expr
end
local function _ts_inline_dispatch_expr(node)
  local cmd = node.cmd
  local args = node.args
  local qflags = node.qflags
  local function arg_text(i) return tostring(args[i] or "") end
  local function arg_q(i) local q = qflags and qflags[i] or false; return q or false end
  local function lit(i) local t = arg_text(i); if arg_q(i) == "bracket" then return nil end; if t:find("${", 1, true) or t:find("$ENV{", 1, true) or t:find("$<", 1, true) then return nil end; return t end
  local function val_expr(i)
    if arg_q(i) == "bracket" then return _ts_lua_str(arg_text(i)) end
    return _ts_expr(arg_text(i), arg_q(i))
  end
  local function rest_table(from)
    local items = {}
    for idx = from, #args do items[#items+1] = _ts_split_expr(arg_text(idx), arg_q(idx)) end
    return "{" .. table.concat(items, ",") .. "}"
  end
  if cmd == "set" then
    if #args < 1 then return nil end
    for i = 1, #args do
      local t = arg_text(i)
      if t == "CACHE" or t == "PARENT_SCOPE" or t == "FORCE" then return nil end
      if t:match("^ENV%{") then return nil end
    end
    local name_e = val_expr(1)
    if #args == 1 then
      return "__inl[\"inline_set\"](" .. name_e .. ", {})"
    end
    return "__inl[\"inline_set\"](" .. name_e .. ", " .. rest_table(2) .. ")"
  elseif cmd == "list" then
    if #args < 2 then return nil end
    local sub = lit(1)
    if not sub then return nil end
    local subup = sub:upper()
    if subup == "LENGTH" then
      if #args ~= 3 then return nil end
      if arg_q(2) == "bracket" then return nil end
      local out_t = lit(3)
      return "__set(" .. _ts_lua_str(out_t or "") .. ", tostring(__inl[\"list_len\"](" .. val_expr(2) .. ")))"
    elseif subup == "GET" then
      if #args ~= 4 then return nil end
      local out_t = lit(4)
      if not out_t then return nil end
      local idxt = lit(3)
      if idxt and idxt:match("^-?%d+$") then
        return "__inl[\"dispatch_list_get\"]( " .. val_expr(2) .. ", " .. tostring(tonumber(idxt)) .. ", " .. _ts_lua_str(out_t) .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ")"
      end
      if arg_q(3) == "bracket" or arg_q(2) == "bracket" then return nil end
      local _isname2 = "false"
      local _ln2 = lit(2)
      if _ln2 and _ln2:match("^[A-Za-z0-9_]+$") then _isname2 = "true" end
      return "__inl[\"list_get2\"]( " .. _ts_lua_str(out_t) .. ", " .. val_expr(2) .. ", " .. val_expr(3) .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ", " .. _isname2 .. ")"
    elseif subup == "APPEND" then
      if #args < 2 then return nil end
      return "__inl[\"list_append\"](" .. val_expr(2) .. ", " .. rest_table(3) .. ")"
    end
    return nil
  elseif cmd == "get_filename_component" then
    if #args < 3 or #args > 5 then return nil end
    if #args >= 4 and arg_text(4) ~= "BASE_DIR" then return nil end
    local out_t = lit(1)
    local mode_t = lit(3)
    if not out_t or not mode_t then return nil end
    local _mu = mode_t:upper()
    if _mu ~= "NAME" and _mu ~= "DIRECTORY" and _mu ~= "PATH" and _mu ~= "EXT" and _mu ~= "NAME_WE" and _mu ~= "REALPATH" then return nil end
    if arg_q(2) == "bracket" then return nil end
    return "__inl[\"gfc\"]( " .. _ts_lua_str(out_t) .. ", " .. val_expr(2) .. ", " .. _ts_lua_str(_mu) .. ")"
  elseif cmd == "string" then
    if #args < 2 then return nil end
    local sub0 = lit(1)
    if not sub0 then return nil end
    local sub0up = sub0:upper()
    if sub0up == "FIND" then
      if #args ~= 4 then return nil end
      local out_t = lit(4)
      if not out_t then return nil end
      return "__inl[\"string_find\"]( " .. _ts_lua_str(out_t) .. ", " .. val_expr(2) .. ", " .. val_expr(3) .. ")"
    elseif sub0up == "REGEX" then
      local op2 = lit(2)
      if not op2 or op2:upper() ~= "REPLACE" then return nil end
      if #args < 6 then return nil end
      local out_t = lit(5)
      if not out_t then return nil end
      local _ins = {}
      for _ii = 6, #args do _ins[#_ins+1] = val_expr(_ii) end
      return "__inl[\"regex_replace\"]( " .. _ts_lua_str(out_t) .. ", " .. val_expr(3) .. ", " .. val_expr(4) .. ", " .. table.concat(_ins, ", ") .. ")"
    end
    return nil
  elseif cmd == "math" then
    if #args < 3 then return nil end
    local s1 = lit(1)
    if not s1 or s1:upper() ~= "EXPR" then return nil end
    for i = 2, #args do if arg_text(i) == "OUTPUT_FORMAT" then return nil end end
    local out_t = lit(2)
    if not out_t then return nil end
    if #args == 3 then
      local e = val_expr(3)
      local parts2 = {}
      local _pos = 1
      return "__inl[\"dispatch_math\"](" .. _ts_lua_str(out_t) .. ", " .. e .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ")"
    end
    return nil
  end
  return nil
end

return {cond=_ts_cond_inline_expr, dispatch=_ts_inline_dispatch_expr}
end)()
local _ts_cond_inline_expr = _ts_inl_emit.cond
local _ts_inline_dispatch_expr = _ts_inl_emit.dispatch
local _TS_BAIL = {}
local function _ts_fail()
  local _info = debug.getinfo(2, "Sl") or {}
  local _lvl = 3
  local _chain = ""
  while _lvl < 8 do
    local _fi = debug.getinfo(_lvl, "Sl")
    if not _fi then break end
    _chain = _chain .. " <-:" .. tostring(_fi.currentline)
    _lvl = _lvl + 1
  end
  error({__ts_bail = true, line = _info.currentline, chain = _chain}, 0)
end
-- True when a break()/continue() at this loop nesting level occurs
-- in nodes[lo..hi]. Nested loops and function/macro definitions
-- own their breaks. Loops without such calls emit their body
-- inline without a per-iteration pcall closure.
local function _range_has_loop_ctl(nodes, lo, hi)
  local depth = 0
  for _ni = lo, hi do
    local _c = nodes[_ni].cmd
    if _c == "foreach" or _c == "while" then depth = depth + 1
    elseif _c == "endforeach" or _c == "endwhile" then depth = depth - 1
    elseif _c == "function" or _c == "macro" then depth = depth + 1
    elseif _c == "endfunction" or _c == "endmacro" then depth = depth - 1
    elseif depth == 0 and (_c == "break" or _c == "continue") then return true end
  end
  return false
end
local function _ts_emit_range(nodes, lo, hi, ind, out)
  local pad = string.rep("  ", ind)
  local i = lo
  while i <= hi do
    local node = nodes[i]
    local cmd = node.cmd
    if cmd == "if" then
      local endif_idx, segs = _find_if(nodes, i, hi)
      if not endif_idx then _ts_fail() end
      local first = true
      for _, seg in ipairs(segs) do
        if seg.cond == "else" then
          out[#out+1] = pad .. "else"
        elseif first then
          local _ci = _ts_cond_inline_expr(seg.cond, seg.qflags, seg.node, _range_mentions_match(nodes, seg.lo, hi))
          if _ci then S._inline_stats.cond = S._inline_stats.cond + 1 end
          out[#out+1] = pad .. "if " .. (_ci or _ts_cond_expr(seg.cond, seg.qflags, seg.node)) .. " then"
        else
          local _ci2 = _ts_cond_inline_expr(seg.cond, seg.qflags, seg.node, _range_mentions_match(nodes, seg.lo, hi))
          if _ci2 then S._inline_stats.cond = S._inline_stats.cond + 1 end
          out[#out+1] = pad .. "elseif " .. (_ci2 or _ts_cond_expr(seg.cond, seg.qflags, seg.node)) .. " then"
        end
        _ts_emit_range(nodes, seg.lo, seg.hi, ind + 1, out)
        first = false
      end
      out[#out+1] = pad .. "end"
      i = endif_idx + 1
    elseif cmd == "foreach" then
      local end_idx = _find_end(nodes, i, hi, "foreach", "endforeach")
      if not end_idx then _ts_fail() end
      local varname_e = _ts_expr(tostring(node.args[1] or ""), false)
      local a2 = node.args[2]
      if a2 == "RANGE" then
        if #node.args < 3 or #node.args > 5 then _ts_fail() end
        local lo_e = _ts_expr(tostring(node.args[3]), false)
        local hi_e, step_e
        if #node.args == 3 then hi_e, step_e = lo_e, "1"; lo_e = "0"
        elseif #node.args == 4 then hi_e, step_e = _ts_expr(tostring(node.args[4]), false), "1"
        else hi_e, step_e = _ts_expr(tostring(node.args[4]), false), _ts_expr(tostring(node.args[5]), false) end
        out[#out+1] = pad .. "do local _fa = __range_int(" .. lo_e .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ") local _fb = __range_int(" .. hi_e .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ") local _fs = __range_int(" .. step_e .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ")"
        out[#out+1] = pad .. "  if _fs == 0 or (_fs > 0 and _fa > _fb) or (_fs < 0 and _fa < _fb) then __foreach_error(" .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ", 'foreach called with incorrect range specification: start ' .. _fa .. ', stop ' .. _fb .. ', step ' .. _fs) end"
        out[#out+1] = pad .. "  __loop_setup(" .. varname_e .. ")"
        out[#out+1] = pad .. "  local _fv = _fa"
        out[#out+1] = pad .. "  while (_fs > 0 and _fv <= _fb) or (_fs < 0 and _fv >= _fb) do"
        out[#out+1] = pad .. "    __set(" .. varname_e .. ", tostring(_fv))"
        local _ctl_range = _range_has_loop_ctl(nodes, i + 1, end_idx - 1)
        if _ctl_range then
          out[#out+1] = pad .. "    local _dokf, _dresf = pcall(function()"
          _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 3, out)
          out[#out+1] = pad .. "    end)"
          out[#out+1] = pad .. "    if not _dokf then if tostring(_dresf):find('__BREAK__$') then break elseif tostring(_dresf):find('__CONTINUE__$') then else error(_dresf, 0) end end"
        else
          _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
        end
        out[#out+1] = pad .. "    _fv = _fv + _fs"
        out[#out+1] = pad .. "  end"
        out[#out+1] = pad .. "  __loop_restore(" .. varname_e .. ")"
        out[#out+1] = pad .. "end"
      elseif a2 == "IN" then
        -- Sectioned forms: single loop var with ITEMS and/or LISTS sections.
        -- ZIP_LISTS and multi-var forms bail to the interpreter.
        local _in_idx = nil
        for _k = 2, #node.args do if node.args[_k] == "IN" then _in_idx = _k; break end end
        if not _in_idx or _in_idx > 2 then _ts_fail() end
        local _sections = {}
        local _cur_mode = nil
        for _k = _in_idx + 1, #node.args do
          local _tok = node.args[_k]
          if _tok == "ITEMS" or _tok == "LISTS" then
            _cur_mode = _tok; _sections[#_sections+1] = {mode = _cur_mode, toks = {}}
          elseif _tok == "ZIP_LISTS" then
            _ts_fail()
          elseif _cur_mode then
            _sections[#_sections].toks[#_sections[#_sections].toks + 1] = _tok
          else
            _ts_fail()
          end
        end
        if #_sections == 0 then _ts_fail() end
        local _seq_parts = {}
        for _, _sec in ipairs(_sections) do
          if _sec.mode == "ITEMS" then
            for _ti, _tk in ipairs(_sec.toks) do
              local _q = false
              for _qk = _in_idx + 1, #node.args do
                if node.args[_qk] == _tk then _q = node.qflags and node.qflags[_qk] or false; break end
              end
              _seq_parts[#_seq_parts+1] = _ts_split_expr(tostring(_tk), _q)
            end
          else
            for _, _tk in ipairs(_sec.toks) do
              _seq_parts[#_seq_parts+1] = "__listvar((" .. _ts_expr(tostring(_tk), false) .. "))"
            end
          end
        end
        out[#out+1] = pad .. "do __loop_setup(" .. varname_e .. ")"
        out[#out+1] = pad .. "  for _, __it in ipairs(__flatten({" .. table.concat(_seq_parts, ",") .. "})) do"
        out[#out+1] = pad .. "    __set(" .. varname_e .. ", __it)"
        if _range_has_loop_ctl(nodes, i + 1, end_idx - 1) then
          out[#out+1] = pad .. "    local _doki, _presi = pcall(function()"
          _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 3, out)
          out[#out+1] = pad .. "    end)"
          out[#out+1] = pad .. "    if not _doki then if tostring(_presi):find('__BREAK__$') then break elseif tostring(_presi):find('__CONTINUE__$') then else error(_presi, 0) end end"
        else
          _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
        end
        out[#out+1] = pad .. "  end"
        out[#out+1] = pad .. "  __loop_restore(" .. varname_e .. ")"
        out[#out+1] = pad .. "end"
      else
        -- legacy items form: quoted stays whole; unquoted splits and drops empties
        local item_exprs = {}
        for k = 2, #node.args do
          local quoted = node.qflags and node.qflags[k] or false
          item_exprs[#item_exprs+1] = _ts_split_expr(tostring(node.args[k]), quoted)
        end
        out[#out+1] = pad .. "do __loop_setup(" .. varname_e .. ")"
        out[#out+1] = pad .. "  for _, __it in ipairs(__flatten_legacy({" .. table.concat(item_exprs, ",") .. "})) do"
        out[#out+1] = pad .. "    __set(" .. varname_e .. ", __it)"
        if _range_has_loop_ctl(nodes, i + 1, end_idx - 1) then
          out[#out+1] = pad .. "    local _dokl, _dresl = pcall(function()"
          _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 3, out)
          out[#out+1] = pad .. "    end)"
          out[#out+1] = pad .. "    if not _dokl then if tostring(_dresl):find('__BREAK__$') then break elseif tostring(_dresl):find('__CONTINUE__$') then else error(_dresl, 0) end end"
        else
          _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
        end
        out[#out+1] = pad .. "  end"
        out[#out+1] = pad .. "  __loop_restore(" .. varname_e .. ")"
        out[#out+1] = pad .. "end"
        -- quoted empties stay whole through __flatten_legacy; unquoted empties drop.
      end
      i = end_idx + 1
    elseif cmd == "while" then
      local end_idx = _find_end(nodes, i, hi, "while", "endwhile")
      if not end_idx then _ts_fail() end
      out[#out+1] = pad .. "do local _wg = 0"
      out[#out+1] = pad .. "  while true do"
      out[#out+1] = pad .. "    _wg = _wg + 1; if _wg > 100000 then error('while loop limit exceeded') end"
      out[#out+1] = pad .. "    if not " .. (_ts_cond_inline_expr(node.args, node.qflags, node) or _ts_cond_expr(node.args, node.qflags, node)) .. " then break end"
      if _range_has_loop_ctl(nodes, i + 1, end_idx - 1) then
        out[#out+1] = pad .. "    local _dokc, _dresc = pcall(function()"
        _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 3, out)
        out[#out+1] = pad .. "    end)"
        out[#out+1] = pad .. "    if not _dokc then if tostring(_dresc):find('__BREAK__$') then break elseif tostring(_dresc):find('__CONTINUE__$') then else error(_dresc, 0) end end"
      else
        _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
      end
      out[#out+1] = pad .. "  end"
      out[#out+1] = pad .. "end"
      i = end_idx + 1
    elseif cmd == "block" then
      local end_idx = _find_block_end(nodes, i, hi)
      if not end_idx then _ts_fail() end
      -- parse block args at emit time (vars only expansion is runtime in interpreter;
      -- here args must be literal keywords: SCOPE_FOR / PROPAGATE with literal names)
      local scope_for = nil; local propagate = {}
      local has_dyn = false
      for _, a in ipairs(node.args) do
        local at = tostring(a)
        if at:find("${", 1, true) then has_dyn = true end
      end
      if has_dyn then _ts_fail() end
      local bi = 1
      while bi <= #node.args do
        local a = tostring(node.args[bi])
        if a == "SCOPE_FOR" then
          scope_for = tostring(node.args[bi + 1] or ""):upper(); bi = bi + 2
        elseif a == "PROPAGATE" then
          bi = bi + 1
          while bi <= #node.args and tostring(node.args[bi]) ~= "SCOPE_FOR" and tostring(node.args[bi]) ~= "PROPAGATE" do
            propagate[#propagate+1] = tostring(node.args[bi]); bi = bi + 1
          end
        else
          _ts_fail()
        end
      end
      local vars_scope = (scope_for == nil or scope_for == "VARIABLES")
      local policies_scope = (scope_for == nil or scope_for == "POLICIES")
      local functions_scope = (scope_for == nil or scope_for == "FUNCTIONS")
      if #propagate > 0 and not vars_scope then _ts_fail() end
      out[#out+1] = pad .. "do"
      if policies_scope then out[#out+1] = pad .. "  local _svp = __save_policies()" end
      if functions_scope then out[#out+1] = pad .. "  local _svf = __save_functions()" end
      if vars_scope then out[#out+1] = pad .. "  __push_dir_scope()" end
      out[#out+1] = pad .. "  local _dokb2, _dresb2 = pcall(function()"
      _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
      out[#out+1] = pad .. "  end)"
      if vars_scope then
        local prop_s = "{" .. table.concat((function() local t = {}; for _, v in ipairs(propagate) do t[#t+1] = _ts_lua_str(v) end; return t end)(), ",") .. "}"
        out[#out+1] = pad .. "  __pop_dir_scope(" .. prop_s .. ")"
      end
      if policies_scope then out[#out+1] = pad .. "  __restore_policies(_svp)" end
      if functions_scope then out[#out+1] = pad .. "  __restore_functions(_svf)" end
      out[#out+1] = pad .. "  if not _dokb2 then error(_dresb2, 0) end"
      out[#out+1] = pad .. "end"
      i = end_idx + 1
    elseif cmd == "function" or cmd == "macro" then
      local endcmd = cmd == "function" and "endfunction" or "endmacro"
      local end_idx = _find_end(nodes, i, hi, cmd, endcmd)
      if not end_idx then _ts_fail() end
      local fname_raw = tostring(node.args[1] or "")
      if fname_raw:find("${", 1, true) then _ts_fail() end
      local fname_l = fname_raw:lower()
      local params = {}
      for k = 2, #node.args do
        local pt = tostring(node.args[k])
        if pt:find("${", 1, true) then _ts_fail() end
        params[#params+1] = pt
      end
      local is_macro = (cmd == "macro")
      out[#out+1] = pad .. "functions[" .. _ts_lua_str("_" .. fname_l) .. "] = functions[" .. _ts_lua_str(fname_l) .. "]"
      out[#out+1] = pad .. "functions[" .. _ts_lua_str(fname_l) .. "] = {params={" .. table.concat((function() local t = {}; for _, v in ipairs(params) do t[#t+1] = _ts_lua_str(v) end; return t end)(), ",") .. "}, is_macro=" .. tostring(is_macro) .. ", name=" .. _ts_lua_str(fname_raw) .. ", transpiled=true, body=function(__eargs, __node)"
      if is_macro then
        out[#out+1] = pad .. "  local __mdecl = {_ts_name=" .. _ts_lua_str(fname_raw) .. ", params={" .. table.concat((function() local t = {}; for _, v in ipairs(params) do t[#t+1] = _ts_lua_str(v) end; return t end)(), ",") .. "}}"
        out[#out+1] = pad .. "  __macro_enter(__mdecl, __eargs)"
        out[#out+1] = pad .. "  local __mok, __mres = pcall(function()"
        _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
        out[#out+1] = pad .. "  end)"
        out[#out+1] = pad .. "  __macro_exit(__mdecl, __eargs)"
        out[#out+1] = pad .. "  if not __mok then error(__mres, 0) end"
      else
        out[#out+1] = pad .. "  local __fdecl = {params={" .. table.concat((function() local t = {}; for _, v in ipairs(params) do t[#t+1] = _ts_lua_str(v) end; return t end)(), ",") .. "}}"
        out[#out+1] = pad .. "  __fn_enter(" .. _ts_lua_str(fname_raw) .. ", __fdecl, __eargs, __node)"
        out[#out+1] = pad .. "  local __fok, __fres = pcall(function()"
        _ts_emit_range(nodes, i + 1, end_idx - 1, ind + 2, out)
        out[#out+1] = pad .. "  end)"
        out[#out+1] = pad .. "  __fn_exit(__fdecl)"
        out[#out+1] = pad .. "  if not __fok then if tostring(__fres):find('__CONTINUE__$') or tostring(__fres):find('__BREAK__$') then error(__fres, 0) elseif not tostring(__fres):find('__RETURN__', 1, true) then error(__fres, 0) end end"
      end
      out[#out+1] = pad .. "end}"
      i = end_idx + 1
    elseif cmd == "return" then
      out[#out+1] = pad .. "error('__RETURN__', 0)"
      i = i + 1
    elseif cmd == "break" then
      out[#out+1] = pad .. "error('__BREAK__', 0)"
      i = i + 1
    elseif cmd == "continue" then
      out[#out+1] = pad .. "error('__CONTINUE__', 0)"
      i = i + 1
    elseif cmd == "endfunction" or cmd == "endmacro" or cmd == "endif" or cmd == "endforeach" or cmd == "endwhile" or cmd == "else" or cmd == "elseif" or cmd == "endblock" then
      _ts_fail()
    else

      local _inl = _ts_inline_dispatch_expr(node)
      if _inl then S._inline_stats.dispatch = S._inline_stats.dispatch + 1
        out[#out+1] = pad .. _inl
      else
        out[#out+1] = pad .. "__dispatch(" .. _ts_lua_str(cmd) .. ", " .. _ts_args_expr(node.args, node.qflags, node) .. ", " .. _ts_lua_str(node.file) .. ", " .. tostring(node.line) .. ", " .. _ts_lua_str(node.orig) .. ")"
      end
      i = i + 1
    end
  end
end
local function _transpile_nodes(nodes, path)
  local key = tostring(path)
  local hit = _transpile_cache[key]
  if hit ~= nil then
    if hit == false then return nil end
    _transpile_stats.hit = _transpile_stats.hit + 1
    return hit
  end
  _transpile_stats.miss = _transpile_stats.miss + 1
  local out = {}
  local _tt0 = _ep2_on and _now() or 0
  local okc, res = pcall(_ts_emit_range, nodes, 1, #nodes, 0, out)
  if _ep2_on then local _tt1 = _now() - _tt0; if _tt1 > 0.2 then io.stderr:write("PROFILE transpile-slow t=" .. string.format("%.2f", _tt1) .. " path=" .. tostring(path) .. "\n") end end
  if not okc then S._tsbail = S._tsbail or {}; local _bk = tostring(type(res) == "table" and ((res.line or "?") .. (res.chain or "")) or res):gsub("%d+", "#"); S._tsbail[_bk] = (S._tsbail[_bk] or 0) + 1 end
  if not okc and os.getenv("CFAKE_DEBUG_TRANSPILE") then io.stderr:write("TSBAIL path=" .. tostring(path) .. " res=" .. tostring(type(res) == "table" and ((res.line or "?") .. (res.chain or "")) or res) .. "\n") end
  if not okc then
    _transpile_stats.bail = _transpile_stats.bail + 1
    _transpile_cache[key] = false
    return nil
  end
  local body = table.concat(out, "\n")
  local chunk_src = "local __set, __get, __env, __q, __split, __cond, __dispatch, __loop_setup, __loop_restore, __range_int, __foreach_error, __flatten, __flatten_legacy, __listvar, __push_dir_scope, __pop_dir_scope, __save_policies, __restore_policies, __save_functions, __restore_functions, __macro_enter, __macro_exit, __fn_enter, __fn_exit, __inl , functions, __getraw, __cacheget = ..." .. "\n" .. body .. "\nreturn true\n"
  if os.getenv("CFAKE_DEBUG_TRANSPILE") then io.stderr:write("TSCHUNK src=\n" .. chunk_src .. "\nTSCHUNK-END\n") end
  local fn, lerr = load(chunk_src, "@" .. tostring(path))
  if not fn and os.getenv("CFAKE_DEBUG_TRANSPILE") then io.stderr:write("TSLOADFAIL path=" .. tostring(path) .. " err=" .. tostring(lerr) .. "\n") end
  if not fn then
    S._tsbail = S._tsbail or {}; local _bk2 = "LOADFAIL " .. tostring(lerr):gsub("%d+", "#"):sub(1, 120); S._tsbail[_bk2] = (S._tsbail[_bk2] or 0) + 1
    _transpile_stats.bail = _transpile_stats.bail + 1
    _transpile_cache[key] = false
    return nil
  end
  _transpile_cache[key] = fn
  return fn
end
local function _transpile_enabled()
  local v = os.getenv("CFAKE_TRANSPILE")
  if v == "0" then return false end
  return true
end
-- Runtime helpers passed to transpiled chunks as varargs.
local _ts_loop_snaps = {}
local function _ts_flatten(tbl)
  local out = {}
  for _, it in ipairs(tbl) do
    if type(it) == "table" and rawget(it, "__quoted") then
      out[#out+1] = it[1] ~= nil and tostring(it[1]) or ""
    elseif type(it) == "table" then
      for _, v in ipairs(it) do if tostring(v) ~= "\001EMPTY\001" then out[#out+1] = tostring(v) end end
    else
      if tostring(it) ~= "\001EMPTY\001" then out[#out+1] = tostring(it) end
    end
  end
  return out
end
local function _ts_listvar(name)
  return list_of(get_var(tostring(name == nil and "" or name)))
end
local function _ts_flatten_legacy(tbl)
  local out = {}
  for _, it in ipairs(tbl) do
    if type(it) == "table" and rawget(it, "__quoted") then
      out[#out+1] = it[1] ~= nil and tostring(it[1]) or ""
    elseif type(it) == "table" then
      for _, v in ipairs(it) do local _sv = tostring(v); if _sv ~= "" and _sv ~= "\001EMPTY\001" then out[#out+1] = _sv end end
    else
      local _sv = tostring(it)
      if _sv ~= "" and _sv ~= "\001EMPTY\001" then out[#out+1] = _sv end
    end
  end
  return out
end
local function _ts_split1(v)
  if S._is_rope(v) then v = S._rope_flat(v) end
  if type(v) == "userdata" and repl.th_flat then v = repl.th_flat(v) end
  if type(v) == "table" then return v end
  v = tostring(v == nil and "" or v)
  if v == "" then return {"\001EMPTY\001"} end
  if not v:find(";", 1, true) then return {v} end
  -- Fast path: plain list text without genex or escapes splits in C.
  -- Genex-aware splitting below keeps $<...> groups intact.
  if repl.list_split and not v:find("$<", 1, true) and not v:find("\\;", 1, true) and not v:find("\001", 1, true) then
    local out = repl.list_split(v)
    if #out > 1 and out[1] == "" then table.remove(out, 1) end
    if #out > 1 and out[#out] == "" then out[#out] = nil end
    if v ~= "" and #out == 0 then out[1] = "" end
    return out
  end
  -- split on plain ; outside genex, \; becomes literal ;
  local out = {}; local cur = ""; local depth = 0
  local i = 1; local n = #v
  while i <= n do
    local ch = v:sub(i, i)
    local nx = v:sub(i + 1, i + 1)
    if ch == "$" and nx == "<" then depth = depth + 1; cur = cur .. "$<"; i = i + 2
    elseif ch == ">" and depth > 0 then depth = depth - 1; cur = cur .. ch; i = i + 1
    elseif ch == "\\" and nx == ";" and depth == 0 then cur = cur .. ";"; i = i + 2
    elseif ch == ";" and depth == 0 then out[#out+1] = cur; cur = ""; i = i + 1
    else cur = cur .. ch; i = i + 1 end
  end
  out[#out+1] = cur
  if #out > 1 and out[1] == "" then table.remove(out, 1) end
  if #out > 1 and out[#out] == "" then out[#out] = nil end
  if v ~= "" and #out == 0 then out[1] = "" end
  return out
end
local function _ts_q(v)
  return tostring(v == nil and "" or v)
end
local function _ts_cond(tbl, file, line)
  local flat = _ts_flatten(tbl)
  local eflags = {}
  -- qflags: transpiled chunks lose per-arg quoted flags after flatten.
  -- Rebuild: quoted args were passed through __q as plain strings.
  -- eval_condition needs qflags only for operator-vs-value decisions.
  -- The chunk marks quoted args by wrapping in a one-element table {v}
  -- via __q? No: __q returns plain string to keep fast path. Here we
  -- treat all as unquoted except tokens that came from literals with
  -- no expansion: those carry no ${} in source text, so unquoted
  -- treatment matches (an unquoted literal STREQUAL stays an operator).
  -- Quoted literals that spell operators need quoted=true. The chunk
  -- encodes them through __cond_q wrapper below via table marks:
  -- __q returns {v, __quoted=true} table instead. See _ts_q2.
  return eval_condition(flat, nil)
end
S._ts_getraw = function(name)
  if S._macro_bindings and #S._macro_bindings > 0 then
    local _topf = S._macro_bindings[#S._macro_bindings]
    local _tv = _topf[name]
    if _tv ~= nil then return _tv end
    for _fi = #S._macro_bindings - 1, 1, -1 do
      local _fv = S._macro_bindings[_fi][name]
      if _fv ~= nil then return _fv end
    end
  end
  local _v, _idx, _present = _resolve_name(name)
  if _present then
    if _v == _UNDEF then
      if S._is_argv_name(name) then local _lv3, _lok3 = S._lazy_argv(name); if _lok3 then return _lv3 end end
      return ""
    end
    if _is_future(_v) then local _mv = _materialize_future(_v); _scope_set(scopes[_idx], name, _mv); return _mv end
    return _v
  end
  local _lv4, _lok4 = S._lazy_argv(name); if _lok4 then return _lv4 end
  local _cv = cache_vars[name]
  if _is_future(_cv) then local _mv2 = _materialize_future(_cv); cache_vars[name] = _mv2; return _mv2 end
  return _cv or ""
end
local function _ts_qmarked(v)
  if S._is_rope(v) then return {v, __quoted = true} end
  if type(v) == "userdata" then return {v, __quoted = true} end
  return {tostring(v == nil and "" or v), __quoted = true}
end
local _ts_math = (function()
local function _ts_math_eval_expr_inner(expr)
  -- Fast paths for the shapes loops actually use. The general
  -- parser below stays the authority for everything else.
  local _a, _op, _b = tostring(expr):match("^%s*(-?%d+)%s*([%+%-])%s*(-?%d+)%s*$")
  if _a ~= nil then
    local _x, _y = tonumber(_a), tonumber(_b)
    if _op == "+" then return _x + _y end
    return _x - _y
  end
  _a, _op, _b = tostring(expr):match("^%s*(-?%d+)%s*([%*/%%])%s*(-?%d+)%s*$")
  if _a ~= nil then
    local _x, _y = tonumber(_a), tonumber(_b)
    if _op == "*" then return _x * _y end
    if _op == "/" then
      if _y == 0 then return "DIV0" end
      local _q = _x / _y
      return _q >= 0 and math.floor(_q) or math.ceil(_q)
    end
    if _y == 0 then return "DIV0" end
    local _r = _x % _y
    if _r ~= 0 and ((_r < 0) ~= ((_x / _y) < 0)) then _r = _r - _y end
    return _r
  end
  local toks = {}
  local pos = 1
  local n = #expr
  while pos <= n do
    local c = expr:sub(pos, pos)
    if c:match("%s") then pos = pos + 1
    elseif c:match("%d") then
      if expr:sub(pos, pos + 1):lower() == "0x" then
        local full = expr:match("^0[xX][0-9a-fA-F]+", pos)
        if not full then return nil end
        toks[#toks+1] = {n = tonumber(full:sub(3), 16) or 0}
        pos = pos + #full
      else
        local full = expr:match("^%d+", pos)
        local v
        if #full > 1 and full:sub(1, 1) == "0" then v = tonumber(full, 8) else v = tonumber(full, 10) end
        if v == nil then return nil end
        toks[#toks+1] = {n = v}
        pos = pos + #full
      end
    elseif expr:sub(pos, pos + 1) == "<<" then toks[#toks+1] = {op = "<<"}; pos = pos + 2
    elseif expr:sub(pos, pos + 1) == ">>" then toks[#toks+1] = {op = ">>"}; pos = pos + 2
    elseif c:match("[%+%-%*/%%%(%)&|^~]") then toks[#toks+1] = {op = c}; pos = pos + 1
    else return nil end
  end
  local tp = 1
  local parse_or
  local function peekop() local tk = toks[tp]; return tk and tk.op end
  local function parse_primary()
    local tk = toks[tp]
    if not tk then return nil end
    if tk.op == "(" then
      tp = tp + 1
      local v = parse_or()
      if v == nil then return nil end
      if peekop() ~= ")" then return nil end
      tp = tp + 1
      return v
    elseif tk.n ~= nil then tp = tp + 1; return tk.n end
    return nil
  end
  local function parse_unary()
    if peekop() == "-" then tp = tp + 1; local v = parse_unary(); if v == nil then return nil end; return -v end
    if peekop() == "+" then tp = tp + 1; return parse_unary() end
    if peekop() == "~" then tp = tp + 1; local v = parse_unary(); if v == nil then return nil end; return _bit.bnot(math.floor(v)) end
    return parse_primary()
  end
  local function parse_mul()
    local v = parse_unary()
    if v == nil then return nil end
    while peekop() == "*" or peekop() == "/" or peekop() == "%" do
      local op = peekop(); tp = tp + 1
      local r = parse_unary()
      if r == nil then return nil end
      if op == "*" then v = v * r
      elseif op == "/" then
        if r == 0 then return "DIV0" end
        local q = v / r
        v = q >= 0 and math.floor(q) or math.ceil(q)
      else
        if r == 0 then return "DIV0" end
        v = v % r
        if v ~= 0 and ((v < 0) ~= ((v / r) < 0)) then v = v - r end
      end
    end
    return v
  end
  local function parse_add()
    local v = parse_mul()
    if v == nil then return nil end
    while peekop() == "+" or peekop() == "-" do
      local op = peekop(); tp = tp + 1
      local r = parse_mul()
      if r == nil then return nil end
      if op == "+" then v = v + r else v = v - r end
    end
    return v
  end
  local function parse_shift()
    local v = parse_add()
    if v == nil then return nil end
    while peekop() == "<<" or peekop() == ">>" do
      local op = peekop(); tp = tp + 1
      local r = parse_add()
      if r == nil then return nil end
      if op == "<<" then v = v * (2 ^ r) else v = math.floor(v / (2 ^ r)) end
    end
    return v
  end
  local function parse_and()
    local v = parse_shift()
    if v == nil then return nil end
    while peekop() == "&" do tp = tp + 1; local r = parse_shift(); if r == nil then return nil end; v = _band(v, r) end
    return v
  end
  local function parse_xor()
    local v = parse_and()
    if v == nil then return nil end
    while peekop() == "^" do tp = tp + 1; local r = parse_and(); if r == nil then return nil end; v = _bxor(v, r) end
    return v
  end
  parse_or = function()
    local v = parse_xor()
    if v == nil then return nil end
    while peekop() == "|" do tp = tp + 1; local r = parse_xor(); if r == nil then return nil end; v = _bor(v, r) end
    return v
  end
  local result = parse_or()
  if result == nil then return nil end
  if result == "DIV0" then return "DIV0" end
  if tp <= #toks then return nil end
  return math.floor(result)
end
local function _ts_dispatch_math_inner(outvar, expr, file, line)
  S._cur_node = {file = file, line = line, orig = "math"}
  local r = _ts_math_eval_expr_inner(tostring(expr == nil and "" or expr))
  if r == "DIV0" then
    local _loc = basename(tostring(file)) .. ":" .. tostring(line)
    io.stderr:write("CMake Error at " .. _loc .. " (math):\n  math cannot evaluate the expression: \"" .. tostring(expr) .. "\": divide by zero.\n\n")
    S.send_error = true
    error("__MATH_ERROR__", 0)
  end
  if r == nil then
    local _loc = basename(tostring(file)) .. ":" .. tostring(line)
    io.stderr:write("CMake Error at " .. _loc .. " (math):\n  math cannot parse the expression: \"" .. tostring(expr) .. "\": syntax error, unexpected end of file (" .. tostring(#tostring(expr)) .. ").\n\n")
    S.send_error = true
    error("__MATH_ERROR__", 0)
  end
  set_var(outvar, tostring(r))
end
return {eval=_ts_math_eval_expr_inner, dispatch=_ts_dispatch_math_inner}
end)()
local _ts_dispatch_math = _ts_math.dispatch
local function _ts_cond_marked(tbl, file, line)
  local flat = {}; local eflags = {}
  for _, it in ipairs(tbl) do
    if type(it) == "table" and rawget(it, "__quoted") then
      flat[#flat+1] = it[1]; eflags[#flat] = true
    elseif type(it) == "table" then
      for _, v in ipairs(it) do if v ~= "\001EMPTY\001" then flat[#flat+1] = v; eflags[#flat] = false end end
    else
      if it ~= "\001EMPTY\001" then flat[#flat+1] = it; eflags[#flat] = false end
    end
  end
  S._cur_node = {file = file, line = line, orig = "if"}
  return eval_condition(flat, eflags)
end
local function _ts_dispatch(cmd, tbl, file, line, orig)
  local flat = {}
  local _flat_q = {}
  for _, it in ipairs(tbl) do
    if type(it) == "table" and rawget(it, "__quoted") then
      flat[#flat+1] = it[1]; _flat_q[#flat] = true
    elseif type(it) == "table" and rawget(it, "__rope") == true then
      flat[#flat+1] = it; _flat_q[#flat] = false
    elseif type(it) == "table" then
      for _, v in ipairs(it) do flat[#flat+1] = v; _flat_q[#flat] = false end
    else
      flat[#flat+1] = it; _flat_q[#flat] = false
    end
  end
  -- drop empties from unquoted only? Executor keeps pieces from split;
  -- quoted empties kept above. Unquoted empty expansion yields {} from
  -- _ts_split1("") so no empty arg appears. Matching.
  if cmd ~= "set" and cmd ~= "list" then
    for _fi = 1, #flat do if flat[_fi] == "\001EMPTY\001" then flat[_fi] = "" end end
  end
  if cmd ~= "string" then
    for _fi = 1, #flat do if S._is_rope(flat[_fi]) then flat[_fi] = S._rope_flat(flat[_fi]) end end
  end
  -- TH userdata reaching handlers as table elements (quoted __q wraps
  -- via _ts_qmarked tostring()s it to "userdata: 0x..." whose length
  -- is small). Flatten here for every command: handlers expect
  -- strings. List handlers that want the raw TH use _th_raw() scope
  -- reads, not args, so this is safe.
  for _fi = 1, #flat do
    if type(flat[_fi]) == "userdata" and repl.th_flat then flat[_fi] = repl.th_flat(flat[_fi]) end
  end
  S._prof_counts.cmds = S._prof_counts.cmds + 1
  S._cur_node = {file = file, line = line, orig = orig, _qflags = _flat_q}
  if not commands[cmd] and not functions[cmd] then
    local _base = nil
    if cmd:sub(-6) == "__prev" then _base = cmd:sub(1, -7)
    elseif cmd:sub(-9) == "__generic" then _base = cmd:sub(1, -10) end
    if _base and _base ~= "" then
      local _pf = functions["_" .. _base]
      if _pf then functions[cmd] = _pf end
    end
  end
  local _ufn = functions[cmd]
  local fn = _ufn or commands[cmd]
  if fn and _ufn then
    for _fi = 1, #flat do if flat[_fi] == "\001EMPTY\001" then flat[_fi] = "" end end
  end
  if fn and not _ufn then
    local _ct0 = _ep2_on and _now() or 0
    local _dok, _dres = pcall(commands[cmd], flat, S._cur_node)
    if _ep2_on then S._cmd_by = S._cmd_by or {}; local _cr = S._cmd_by[cmd]; if not _cr then _cr = {n = 0, t = 0}; S._cmd_by[cmd] = _cr end; _cr.n = _cr.n + 1; _cr.t = _cr.t + (_now() - _ct0) end
    if not _dok and (tostring(_dres):find("__CONTINUE__$") or tostring(_dres):find("__BREAK__$")) then error(_dres, 0) end
    if not _dok and tostring(_dres) ~= "__MATH_ERROR__" then error(_dres, 0) end
    return
  end
  if fn then
    if fn.transpiled and fn.body then
      local _ok, _res = pcall(fn.body, flat, S._cur_node)
      if not _ok and fn.is_macro and tostring(_res):find("__RETURN__", 1, true) then error(_res, 0) end
      if not _ok and (tostring(_res):find("__CONTINUE__$") or tostring(_res):find("__BREAK__$")) then error(_res, 0) end
      if not _ok and not tostring(_res):find("__RETURN__", 1, true) then
        local _rs = tostring(_res)
        if _rs:find("CMake Error at ", 1, true) then
          local _frame = "\n  " .. basename(tostring(file)) .. ":" .. tostring(line) .. " (" .. tostring(orig) .. ")"
          if _rs:find("Call Stack", 1, true) then _rs = _rs .. _frame else _rs = _rs .. "\nCall Stack (most recent call first):" .. _frame end
          error(_rs, 0)
        else error(_res) end
      end
      return
    end
    -- interpreted function/macro: route through executor machinery by
    -- simulating the call the same way do_execute_nodes does.
    local f = fn
    local saved = {}
    local push_scope = not f.is_macro
    if push_scope then scopes[#scopes+1] = _scope_new(true) end
    local sc = cur_scope()
    if not f.is_macro then
      local _defnode = f.defnode or (f.nodes and f.nodes[f.lo - 1])
      _scope_set(sc, "CMAKE_CURRENT_FUNCTION", f.name)
      if _defnode then
        _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_FILE", _defnode.file)
        _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_DIR", dirname(tostring(_defnode.file)))
        _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_LINE", tostring(_defnode.line))
      end
    end
    local _macro_seq0 = _write_seq
    local _macro_plain_argv = rawget(sc, "_argv"); local _macro_plain_argc = rawget(sc, "_argc_params")
    if f.is_macro then
      local function _msnap(_nm) return {had = _scope_has_own(sc, _nm), val = sc[_nm]} end
      for _, pname in ipairs(f.params) do saved[pname] = _msnap(pname) end
      saved["ARGC"] = S._msnap_lazy(sc, "ARGC"); saved["ARGV"] = S._msnap_lazy(sc, "ARGV"); saved["ARGN"] = S._msnap_lazy(sc, "ARGN")
      for _ai2 = 0, #flat - 1 do saved["ARGV" .. _ai2] = S._msnap_lazy(sc, "ARGV" .. _ai2) end
      saved["ARGV0"] = S._msnap_lazy(sc, "ARGV0")
    end
    for idx, pname in ipairs(f.params) do _scope_set(sc, pname, flat[idx]) end
    local _macro_frame = nil
    if f.is_macro then
      _macro_frame = {}
      for idx, pname in ipairs(f.params) do _macro_frame[pname] = flat[idx] end
      S._macro_bindings = S._macro_bindings or {}
      S._macro_bindings[#S._macro_bindings+1] = _macro_frame
    end
    local _saved_mb = nil
    if not f.is_macro and S._macro_bindings and #S._macro_bindings > 0 then
      _saved_mb = S._macro_bindings; S._macro_bindings = {}
    end
    sc._argv = flat; sc._argc_params = #(f.params)
    S._call_stack = S._call_stack or {}
    S._call_stack[#S._call_stack+1] = S._cur_node
    S._argv_stack = S._argv_stack or {}
    S._argv_stack[#S._argv_stack+1] = {argc = #flat, argv = flat}
    if f.is_macro then S._macro_depth = (S._macro_depth or 0) + 1 end
    local _saved_fds = S._fn_dir_scope
    if not f.is_macro then S._fn_dir_scope_stack = S._fn_dir_scope_stack or {}; S._fn_dir_scope_stack[#S._fn_dir_scope_stack+1] = #scopes - 1; S._fn_dir_scope = #scopes - 1 end
    local ok, res
    if f.transpiled and f.body then ok, res = pcall(f.body, flat, S._cur_node) else ok, res = pcall(do_execute_nodes, f.nodes, f.lo, f.hi) end
    if S._fn_dir_scope_stack and #S._fn_dir_scope_stack > 0 then S._fn_dir_scope_stack[#S._fn_dir_scope_stack] = nil end
    S._fn_dir_scope = _saved_fds
    if f.is_macro then S._macro_depth = (S._macro_depth or 1) - 1 end
    if _saved_mb then S._macro_bindings = _saved_mb end
    if _macro_frame and S._macro_bindings then S._macro_bindings[#S._macro_bindings] = nil end
    S._argv_stack[#S._argv_stack] = nil
    S._call_stack[#S._call_stack] = nil
    if f.is_macro and saved then
      local _msc = cur_scope()
      for _idx2, _pn2 in ipairs(f.params) do
        if flat[_idx2] ~= _pn2 then
          local _sv = saved[_pn2]
          if _sv then if _sv.had then _scope_set(_msc, _pn2, _sv.val) else _scope_del(_msc, _pn2) end end
        end
      end
      for _k, _sv in pairs(saved) do
        if _k == "ARGC" or _k == "ARGV" or _k == "ARGN" or _k == "ARGV0" or _k:match("^ARGV%d+$") then
          if _sv.own then _scope_set(_msc, _k, _sv.val)
          elseif _sv.had then S._hist_truncate(_msc, _k, _macro_seq0)
          else S._hist_truncate(_msc, _k, _macro_seq0) end
        end
      end
      _msc._argv = _macro_plain_argv; _msc._argc_params = _macro_plain_argc
    end
    if push_scope then table.remove(scopes) end
    if not ok then
      if tostring(res):find("__CONTINUE__$") or tostring(res):find("__BREAK__$") then
        error(res, 0)
      elseif tostring(res):find("__RETURN__", 1, true) then
        if f.is_macro then error(tostring(res), 0) end
      else error(res, 0) end
    end
    return
  end
  -- unknown command fallback mirrors executor tail (noop table + error)
  local noop = {cmake_file_api=1, cpack_add_component=1, cpack_add_install_type=1,
    define_property=1, get_directory_property=1, set_directory_properties=1,
    variable_watch=1, trace=1, write_file=1, set_package_properties=1, set_feature_info=1, configure_package_config_file=1,
    include_regular_expression=1, include_guard=1, mark_as_advanced=1}
  if cmd == "configure_package_config_file" then
    local input, output = flat[1], flat[2]
    if input and input:sub(1,1) ~= "/" and not file_exists(input) then
      local cand = cur_dir().src .. "/" .. input
      if file_exists(cand) then input = cand end
    end
    if output and output:sub(1,1) ~= "/" then output = cur_dir().bin .. "/" .. output end
    local data = read_all(input)
    if not data then fatal("configure_package_config_file: input file not found: " .. tostring(input)) end
    if data then
      for k = 3, #flat do
        if flat[k] == "PATH_VARS" then
          local _relmode = false
          for _k2 = 3, #flat do if flat[_k2] == "PACKAGE_RELATIVE" then _relmode = true end end
          for m = k + 1, #flat do if flat[m] == "INSTALL_DESTINATION" or flat[m] == "@ONLY" or flat[m] == "NO_SET_AND_CHECK_MACRO" or flat[m] == "NO_CHECK_REQUIRED_COMPONENTS_MACRO" or flat[m] == "PACKAGE_RELATIVE" then break end
            local _pv = get_var(flat[m]) or ""
            if _relmode then
              local _pfx = get_var("CMAKE_INSTALL_PREFIX") or ""
              if _pfx ~= "" and _pv:sub(1, #_pfx + 1) == _pfx .. "/" then _pv = _pv:sub(#_pfx + 2) end
            elseif _pv ~= "" and _pv:sub(1,1) ~= "/" and _pv:sub(1,2) ~= "$" then
              _pv = "${PACKAGE_PREFIX_DIR}/" .. _pv:gsub("^/+", "")
            end
            set_var("PACKAGE_" .. flat[m], _pv) end
        end
      end
      write_all(output, substitute_config(data, true))
      gen_headers[#gen_headers+1] = tostring(output)
    end
    return
  elseif cmd == "write_basic_package_version_file" then
    local outfile = flat[1]; local ver = ""
    if outfile and tostring(outfile):sub(1,1) ~= "/" then outfile = cur_dir().bin .. "/" .. tostring(outfile) end
    for k = 2, #flat do if flat[k] == "VERSION" then ver = flat[k+1] end end
    if ver == "" then ver = get_var("PROJECT_VERSION") or "" end
    local body = 'set(PACKAGE_VERSION "' .. ver .. '")\n'
      .. 'if("${PACKAGE_VERSION}" VERSION_LESS "${PACKAGE_FIND_VERSION}")\n  set(PACKAGE_VERSION_COMPATIBLE FALSE)\nelse()\n  set(PACKAGE_VERSION_COMPATIBLE TRUE)\n  if("${PACKAGE_VERSION}" VERSION_EQUAL "${PACKAGE_FIND_VERSION}")\n    set(PACKAGE_VERSION_EXACT TRUE)\n  endif()\nendif()\n'
    write_all(outfile, body)
    return
  elseif cmd == "cmake_host_system_information" then
    local _resvar, _query = nil, nil
    for _hi = 1, #flat do
      if flat[_hi] == "RESULT" then _resvar = flat[_hi + 1]
      elseif flat[_hi] == "QUERY" then _query = flat[_hi + 1] end
    end
    local _q = tostring(_query or ""):upper()
    local _val = nil
    if _q == "HAS_SSE2" then
      local _h = io.popen("grep -qm1 sse2 /proc/cpuinfo 2>/dev/null && echo 1 || echo 0")
      _val = _h and (_h:read("*l") or "0") or "0"; if _h then _h:close() end
    elseif _q == "HAS_SSE" then
      local _h = io.popen("grep -qm1 sse /proc/cpuinfo 2>/dev/null && echo 1 || echo 0")
      _val = _h and (_h:read("*l") or "0") or "0"; if _h then _h:close() end
    elseif _q == "HOSTNAME" then
      local _h = io.popen("hostname 2>/dev/null")
      _val = _h and (_h:read("*l") or "") or ""; if _h then _h:close() end
    elseif _q == "OS_NAME" then _val = get_var("CMAKE_HOST_SYSTEM_NAME") or "Linux"
    elseif _q == "OS_RELEASE" then _val = get_var("CMAKE_HOST_SYSTEM_VERSION") or ""
    elseif _q == "OS_VERSION" then _val = get_var("CMAKE_HOST_SYSTEM_VERSION") or ""
    elseif _q == "PROCESSOR_DESCRIPTION" then _val = get_var("CMAKE_HOST_SYSTEM_PROCESSOR") or ""
    elseif _q == "PROCESSOR_NAME" then _val = get_var("CMAKE_HOST_SYSTEM_PROCESSOR") or ""
    elseif _q == "NUMBER_OF_LOGICAL_CORES" or _q == "NUMBER_OF_PHYSICAL_CORES" then
      local _h = io.popen("nproc 2>/dev/null")
      _val = _h and (_h:read("*l") or "1") or "1"; if _h then _h:close() end
      _val = tostring(_val):gsub("%s+$", "")
    elseif _q == "TOTAL_PHYSICAL_MEMORY" then _val = "0"
    elseif _q == "AVAILABLE_PHYSICAL_MEMORY" then _val = "0"
    elseif _q == "TOTAL_VIRTUAL_MEMORY" then _val = "0"
    elseif _q == "AVAILABLE_VIRTUAL_MEMORY" then _val = "0"
    else _val = ""
    end
    if _resvar then set_var(tostring(_resvar), tostring(_val or "")) end
    return
  elseif cmd == "cmake_language" then
    error("__TS_FALLBACK__")
  end
  if noop[cmd] then return end
  error("cfake: unknown command '" .. tostring(orig) .. "' at " .. tostring(file) .. ":" .. tostring(line))
end
local _ts_run_nodes
_G._ts_exec_file = function(nodes, path)
  local _tr = _ts_run_nodes(nodes, path)
  if _tr ~= nil then return true, nil end
  return pcall(do_execute_nodes, nodes, 1, #nodes)
end
_ts_run_nodes = function(nodes, path)
  if not _transpile_enabled() then return nil end
  local fn = _transpile_nodes(nodes, path)
  if not fn then return nil end
  local _get_env2 = function(k) return os.getenv(k) or "" end
  local _ts_get = function(n)
    if S._macro_bindings and #S._macro_bindings > 0 then
      local _topf = S._macro_bindings[#S._macro_bindings]
      local _tv = _topf[n]
      if _tv ~= nil then return tostring(_tv) end
      for _fi = #S._macro_bindings - 1, 1, -1 do
        local _fv = S._macro_bindings[_fi][n]
        if _fv ~= nil then return tostring(_fv) end
      end
    end
    local v = get_var(n); if v == nil then return "" end; return tostring(v)
  end
  local _ts_cacheget = function(n)
    local v = cache_vars[n]
    if v == nil then v = get_var(n) end
    if S._is_rope and S._is_rope(v) then v = S._rope_flat(v) end
    if v == nil then return "" end
    return tostring(v)
  end
  local ok, res = pcall(fn, set_var, _ts_get, _get_env2, _ts_qmarked, _ts_split1, _ts_cond_marked, _ts_dispatch,
    function(name)
      local cs = cur_scope()
      _ts_loop_snaps[name] = _ts_loop_snaps[name] or {}
      local _stk = _ts_loop_snaps[name]
      _stk[#_stk+1] = {had = _scope_has_own(cs, name), val = cs[name], visible = get_var(name)}
    end,
    function(name)
      local _stk = _ts_loop_snaps[name]
      if not _stk or #_stk == 0 then return end
      local snap = _stk[#_stk]
      _stk[#_stk] = nil
      if #_stk == 0 then _ts_loop_snaps[name] = nil end
      if policy_old("CMP0124") then
        _scope_set(cur_scope(), name, snap.visible ~= nil and snap.visible or "")
      elseif snap.had then
        _scope_set(cur_scope(), name, snap.val)
      else
        _scope_set(cur_scope(), name, _UNDEF)
      end
    end,
    function(tok, file, line)
      local _n = tonumber(tok)
      if _n == nil or not tostring(tok):match("^-?%d+$") then
        error("CMake Error at " .. basename(tostring(file)) .. ":" .. tostring(line) .. " (foreach):\n  foreach Invalid integer: '" .. tostring(tok) .. "'", 0)
      end
      if #tostring(tok):gsub("^%-", "") > 10 then
        error("CMake Error at " .. basename(tostring(file)) .. ":" .. tostring(line) .. " (foreach):\n  foreach Integer out of range: '" .. tostring(tok) .. "'", 0)
      end
      return math.floor(_n)
    end,
    function(file, line, msg)
      error("CMake Error at " .. basename(tostring(file)) .. ":" .. tostring(line) .. " (foreach):\n  " .. msg, 0)
    end,
    _ts_flatten, _ts_flatten_legacy, _ts_listvar,
    function()
      scopes[#scopes+1] = _scope_new(false)
      scopes[#scopes].__cfake_block_scope = true
    end,
    function(propagate)
      local par = scopes[#scopes - 1]
      if par then
        for _, _vn in ipairs(propagate or {}) do
          local _vv = _scope_visible(_vn)
          if _vv ~= nil then _scope_set(par, _vn, _vv) else _scope_del(par, _vn) end
        end
      end
      table.remove(scopes)
    end,
    function()
      local s = {}; for _k, _v in pairs(policy_states) do s[_k] = _v end; return s
    end,
    function(s) policy_states = s end,
    function()
      local s = {}; for _k, _v in pairs(functions) do s[_k] = _v end; return s
    end,
    function(s)
      for _k in pairs(functions) do if s[_k] == nil then functions[_k] = nil end end
      for _k, _v in pairs(s) do functions[_k] = _v end
    end,
    function(decl, eargs)
      if _ep2_on then S._mac_tstack = S._mac_tstack or {}; S._mac_tstack[#S._mac_tstack+1] = {(decl and decl._ts_name) or "macro", _now()} end
      local sc = cur_scope()
      local saved = {}
      saved["__seq0"] = _write_seq; saved["__plain_argv"] = rawget(sc, "_argv"); saved["__plain_argc"] = rawget(sc, "_argc_params")
      local function _msnap(_nm) return {had = _scope_has_own(sc, _nm), val = sc[_nm]} end
      for _, pname in ipairs(decl.params) do saved[pname] = _msnap(pname) end
      saved["ARGC"] = S._msnap_lazy(sc, "ARGC"); saved["ARGV"] = S._msnap_lazy(sc, "ARGV"); saved["ARGN"] = S._msnap_lazy(sc, "ARGN")
      for _ai2 = 0, #eargs - 1 do saved["ARGV" .. _ai2] = S._msnap_lazy(sc, "ARGV" .. _ai2) end
      saved["ARGV0"] = S._msnap_lazy(sc, "ARGV0")
      S._ts_macro_stack = S._ts_macro_stack or {}
      S._ts_macro_stack[#S._ts_macro_stack+1] = {decl = decl, saved = saved}
      for idx, pname in ipairs(decl.params) do _scope_set(sc, pname, eargs[idx]) end
      local frame = {}
      for idx, pname in ipairs(decl.params) do frame[pname] = eargs[idx] end
      S._macro_bindings = S._macro_bindings or {}
      S._macro_bindings[#S._macro_bindings+1] = frame
      sc._argv = eargs; sc._argc_params = #(decl.params)
      S._macro_depth = (S._macro_depth or 0) + 1
    end,
    function(decl, eargs)
      if _ep2_on and S._mac_tstack and #S._mac_tstack > 0 then local _ent = S._mac_tstack[#S._mac_tstack]; S._mac_tstack[#S._mac_tstack] = nil; S._mac_by = S._mac_by or {}; local _rec = S._mac_by[_ent[1]]; if not _rec then _rec = {n = 0, t = 0}; S._mac_by[_ent[1]] = _rec end; _rec.n = _rec.n + 1; _rec.t = _rec.t + (_now() - _ent[2]) end
      S._macro_depth = (S._macro_depth or 1) - 1
      if S._macro_bindings then S._macro_bindings[#S._macro_bindings] = nil end
      local sc = cur_scope()
      local _rent = S._ts_macro_stack and S._ts_macro_stack[#S._ts_macro_stack]
      if _rent then S._ts_macro_stack[#S._ts_macro_stack] = nil end
      local saved = _rent and _rent.saved or decl._saved
      if saved then
        for _idx2, _pn2 in ipairs(decl.params) do
          if eargs[_idx2] ~= _pn2 then
            local _sv = saved[_pn2]
            if _sv then if _sv.had then _scope_set(sc, _pn2, _sv.val) else _scope_del(sc, _pn2) end end
          end
        end
        for _k, _sv in pairs(saved) do
          if _k == "ARGC" or _k == "ARGV" or _k == "ARGN" or _k == "ARGV0" or _k:match("^ARGV%d+$") then
            if _sv.own then _scope_set(sc, _k, _sv.val) else S._hist_truncate(sc, _k, saved["__seq0"]) end
          end
        end
        sc._argv = saved["__plain_argv"]; sc._argc_params = saved["__plain_argc"]
      end
    end,
    function(fname, decl, eargs, node)
      if _ep2_on then S._fn_tstack = S._fn_tstack or {}; S._fn_tstack[#S._fn_tstack+1] = {fname, _now(), 0, decl} end
      local _saved_mb0 = nil
      if S._macro_bindings and #S._macro_bindings > 0 then _saved_mb0 = S._macro_bindings; S._macro_bindings = {} end
      scopes[#scopes+1] = _scope_new(true)
      local _newsc = cur_scope()
      -- tag lives in shell; no _own write
      local sc = _newsc
      for idx, pname in ipairs(decl.params) do _scope_set(sc, pname, eargs[idx]) end
      sc._argv = eargs; sc._argc_params = #(decl.params)
      local _defnode = decl._defnode
      _scope_set(sc, "CMAKE_CURRENT_FUNCTION", fname)
      if _defnode then
        _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_FILE", _defnode.file)
        _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_DIR", dirname(tostring(_defnode.file)))
        _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_LINE", tostring(_defnode.line))
      end
      S._call_stack = S._call_stack or {}
      S._call_stack[#S._call_stack+1] = node
      S._argv_stack = S._argv_stack or {}
      S._argv_stack[#S._argv_stack+1] = {argc = #eargs, argv = eargs}
      S._ts_fn_stack = S._ts_fn_stack or {}
      S._ts_fn_stack[#S._ts_fn_stack+1] = {prev = S._fn_dir_scope, idx = #scopes - 1, saved_mb = _saved_mb0}
      S._fn_dir_scope_stack = S._fn_dir_scope_stack or {}; S._fn_dir_scope_stack[#S._fn_dir_scope_stack+1] = #scopes - 1
      S._fn_dir_scope = #scopes - 1
    end,
    function(decl)
      if _ep2_on and S._fn_tstack and #S._fn_tstack > 0 then local _ent = S._fn_tstack[#S._fn_tstack]; local _popi = #S._fn_tstack; for _pi2 = #S._fn_tstack, 1, -1 do if S._fn_tstack[_pi2][4] == decl then _popi = _pi2; break end end; _ent = S._fn_tstack[_popi]; table.remove(S._fn_tstack, _popi); S._fn_by = S._fn_by or {}; local _rec = S._fn_by[_ent[1]]; if not _rec then _rec = {n = 0, t = 0, x = 0}; S._fn_by[_ent[1]] = _rec end; local _span = _now() - _ent[2]; _rec.n = _rec.n + 1; _rec.t = _rec.t + _span; _rec.x = _rec.x + (_span - (_ent[3] or 0)); local _par = S._fn_tstack[#S._fn_tstack]; if _par then _par[3] = _par[3] + _span end end
      local _rent2 = S._ts_fn_stack and S._ts_fn_stack[#S._ts_fn_stack]
      if _rent2 and _rent2.saved_mb ~= nil then S._macro_bindings = _rent2.saved_mb end
      if S._fn_dir_scope_stack and #S._fn_dir_scope_stack > 0 then S._fn_dir_scope_stack[#S._fn_dir_scope_stack] = nil end
      if _rent2 then S._ts_fn_stack[#S._ts_fn_stack] = nil; S._fn_dir_scope = _rent2.prev elseif decl and decl._saved_fds and decl._saved_fds > 1 then S._fn_dir_scope = decl._saved_fds - 1 else S._fn_dir_scope = nil end
      S._argv_stack[#S._argv_stack] = nil
      S._call_stack[#S._call_stack] = nil
      table.remove(scopes)
    end,
    {inline_set=_inl_rt.set, list_len=_inl_rt.list_len, list_get=_inl_rt.list_get, dispatch_list_get=_inl_rt.dispatch_list_get, list_append=_inl_rt.list_append, dispatch_math=_ts_dispatch_math, cond_bin=_inl_rt.cond_bin, truthy=_inl_rt.truthy, matches=_inl_rt.matches, cond_op_ok=_inl_rt.cond_op_ok, regex_replace=_inl_rt.regex_replace, string_find=_inl_rt.string_find, list_get2=_inl_rt.list_get2, gfc=_inl_rt.gfc},
    functions, S._ts_getraw, _ts_cacheget)
  if not ok then
    if tostring(res):find("__RETURN__$") then return true end
    if tostring(res):find("__TS_FALLBACK__", 1, true) then
      return nil
    end
    error(res, 0)
  end
  return true
end
S._transpile_run_nodes = _ts_run_nodes
end


reg("cmake_language", function(eargs, node)
          local _cl1 = tostring(eargs[1] or ""):upper()
          local _cl2 = tostring(eargs[2] or ""):upper()
          if _cl1 == "DEFER" and (_cl2 == "CALL" or _cl2 == "ID_VAR") then
            -- DEFER [DIRECTORY dir] CALL command [args...]
            local _di = 3
            local _ddir = nil
            local _dargs = {}
            local _idvar = nil
            if _cl2 == "ID_VAR" then
              _idvar = tostring(eargs[3] or "")
              _di = 4
            elseif tostring(eargs[3] or ""):upper() == "ID_VAR" then
              _idvar = tostring(eargs[4] or "")
              _di = 5
            elseif tostring(eargs[3] or ""):upper() == "DIRECTORY" then
              _ddir = tostring(eargs[4] or "")
              _di = 5
              if tostring(eargs[_di] or ""):upper() == "ID_VAR" then
                _idvar = tostring(eargs[_di + 1] or "")
                _di = _di + 2
              end
            end
            if tostring(eargs[_di] or ""):upper() == "CALL" then _di = _di + 1 end
            if _idvar and _idvar ~= "" then set_var(_idvar, "__cfake_defer_0") end
            if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACEDEFERREG cmd=[" .. tostring(eargs[_di] or "") .. "] curdir=" .. tostring(cur_dir() and cur_dir().src) .. " scope_cur=" .. tostring(get_var("CMAKE_CURRENT_SOURCE_DIR")) .. " listdir=" .. tostring(get_var("CMAKE_CURRENT_LIST_DIR")) .. "\n") end
            local _dcmd = tostring(eargs[_di] or ""):lower()
            for _k = _di + 1, #eargs do _dargs[#_dargs+1] = eargs[_k] end
            local _dfn = functions[_dcmd] or commands[_dcmd]
            if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACEDEFERREG2 cmd=[" .. tostring(eargs[_di] or "") .. "] fn=" .. tostring(_dfn and (_dfn.name or type(_dfn))) .. "\n") end
            if _dfn then
              -- Resolve target directory record for DIRECTORy form.
              local _tdir = cur_dir()
              if _ddir and _ddir ~= "" then
                local _found = nil
                for _, _dr in ipairs(dir_stack) do
                  if _dr.src == _ddir then _found = _dr; break end
                end
                _tdir = _found or _tdir
              end
              local _drec = {src = _tdir.src, bin = _tdir.bin, defines = _tdir.defines, includes = _tdir.includes, link_libs = _tdir.link_libs, compile_opts = _tdir.compile_opts, link_opts = _tdir.link_opts, linkdirs = _tdir.linkdirs, dir_props = _tdir.dir_props}
              deferred_calls[#deferred_calls+1] = {fn = _dfn, args = _dargs, is_macro = (functions[_dcmd] and functions[_dcmd].is_macro) or false, dir = _drec, scope = cur_scope()}
            end
          elseif _cl1 == "CALL" then
            local _ccmd = tostring(eargs[2] or ""):lower()
            local _cargs = {}
            for _k = 3, #eargs do _cargs[#_cargs+1] = eargs[_k] end
            local _cfn = functions[_ccmd]
            if _cfn then
              if _cfn.is_macro then
                local _saved2 = {}
                local _sc2 = cur_scope()
                for _, _pn in ipairs(_cfn.params) do _saved2[_pn] = {had = _sc2[_pn] ~= nil, val = _sc2[_pn]} end
                for _idx3, _pn in ipairs(_cfn.params) do _sc2[_pn] = _cargs[_idx3] end
                local _mframe = {}
                for _idx3, _pn in ipairs(_cfn.params) do _mframe[_pn] = _cargs[_idx3] end
                S._macro_bindings = S._macro_bindings or {}
                S._macro_bindings[#S._macro_bindings+1] = _mframe
                S._macro_depth = (S._macro_depth or 0) + 1
                local _ok3, _res3
                if _cfn.transpiled and _cfn.body then _ok3, _res3 = pcall(_cfn.body, _cargs, node) else _ok3, _res3 = pcall(do_execute_nodes, _cfn.nodes, _cfn.lo, _cfn.hi) end
                S._macro_depth = (S._macro_depth or 1) - 1
                S._macro_bindings[#S._macro_bindings] = nil
                for _pn, _sv in pairs(_saved2) do
                  if _cargs[_pn] ~= _pn then
                    if _sv.had then _sc2[_pn] = _sv.val else _sc2[_pn] = nil end
                  end
                end
                if not _ok3 and not tostring(_res3):find("__RETURN__", 1, true) then error(_res3) end
              else
                local _pushed = not (_cfn.transpiled and _cfn.body)
                if _pushed then scopes[#scopes+1] = _scope_new(true) end
                local _sc3 = cur_scope()
                for _idx3, _pn in ipairs(_cfn.params) do _scope_set(_sc3, _pn, _cargs[_idx3]) end
                _sc3._argv = _cargs; _sc3._argc_params = #(_cfn.params)
                local _savedfb = S._fn_dir_scope
                S._fn_dir_scope_stack = S._fn_dir_scope_stack or {}; S._fn_dir_scope_stack[#S._fn_dir_scope_stack+1] = #scopes - 1
                S._fn_dir_scope = #scopes - 1
                local _ok4, _res4
                if _cfn.transpiled and _cfn.body then _ok4, _res4 = pcall(_cfn.body, _cargs, node) else _ok4, _res4 = pcall(do_execute_nodes, _cfn.nodes, _cfn.lo, _cfn.hi) end
                if S._fn_dir_scope_stack and #S._fn_dir_scope_stack > 0 then S._fn_dir_scope_stack[#S._fn_dir_scope_stack] = nil end
                S._fn_dir_scope = _savedfb
                if _pushed then table.remove(scopes) end
                if not _ok4 and not tostring(_res4):find("__RETURN__", 1, true) then error(_res4) end
              end
            elseif commands[_ccmd] then
              local _ok5, _res5 = pcall(commands[_ccmd], _cargs, node)
              if not _ok5 then error(_res5) end
            end
          elseif _cl1 == "EVAL" then
            if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE eval-code=[" .. tostring(eargs[3] or "") .. "] curdir=" .. tostring(cur_dir() and cur_dir().src) .. "\n") end
            local _code = nil
            for _i = 1, #eargs do if eargs[_i] == "CODE" then _code = eargs[_i + 1] end end
            if _code ~= nil then
              S._eval_counter = (S._eval_counter or 0) + 1
              local _tmp = (cur_dir().bin or CFAKE_BUILDDIR) .. "/CMakeFiles/cfake-eval-" .. tostring(S._eval_counter) .. ".cmake"
              do local _mh = io.popen("mkdir -p -- '" .. dirname(_tmp):gsub("'", "'\\''") .. "'"); if _mh then _mh:close() end end
              local _tf = io.open(_tmp, "w"); if _tf then _tf:write(_code); _tf:close() end
              read_cache_invalidate(_tmp)
              local _enodes = parse_file(_tmp)
              local _eok, _eres = _ts_exec_file(_enodes, _tmp)
              if not _eok and not tostring(_eres):find("__RETURN__", 1, true) then error(_eres) end
            end
          end

end)

do_execute_nodes = function(nodes, lo, hi)
  local i = lo
  local _gc_tick = 0
  while i <= hi do
    _gc_tick = _gc_tick + 1
    if _gc_tick >= 2000 then _gc_tick = 0; local _gt = _now(); collectgarbage("step", 200); S._prof_counts.gc_t = S._prof_counts.gc_t + (_now() - _gt) end
    local node = nodes[i]
    local cmd = node.cmd
    local _pk = nil
    if _prof_on then _pk = _kind_of(cmd, functions[cmd] ~= nil and commands[cmd] == nil); _kind_n[_pk] = (_kind_n[_pk] or 0) + 1; _prof_push(_pk) end
    if cmd == "if" then
      local _t_if0 = _ep2_on and _now() or 0
      local endif_idx, segs = _find_if(nodes, i, hi)
      if not endif_idx then error("cfake: if without endif starting at " .. node.file .. ":" .. node.line) end
      if _ep2_on then _prof_acc("if_scan", _t_if0); _ep2_n.if_scan = _ep2_n.if_scan + 1; _t_if0 = _now() end
      for _, seg in ipairs(segs) do
        local take = false
        if seg.cond == "else" then take = true
        else
          local eargs = {}
          local eflags = {}
          -- single expansion pass (vars + genex): expanding twice would
          -- rescan inserted values, mangling literal ${...} text
          -- Unquoted ${var} with an empty value contributes NO argument
          -- (upstream list expansion). Quoted empties stay one argument.
          -- Track remapped qflags alongside so indices stay aligned.
          for _ai, a in ipairs(seg.cond) do
            local _bracket = seg.qflags and seg.qflags[_ai] == "bracket"
            local _exp = _bracket and tostring(a) or restore_protected(expand_vars(tostring(a)))
            local _quoted = seg.qflags and seg.qflags[_ai]
            if _exp == "" and not _quoted then
              -- drop empty unquoted expansion entirely
            elseif _quoted then
              eargs[#eargs+1] = _exp; eflags[#eargs] = true
            else
              -- Unquoted list values splice into separate arguments.
              -- The spliced tokens are unquoted for operator purposes.
              for _item in _exp:gmatch("[^;]+") do
                eargs[#eargs+1] = _item; eflags[#eargs] = false
              end
              if _exp:sub(1, 1) == ";" then
                local _nsemi = select(2, _exp:gsub("[^;]", ""))
                table.insert(eargs, #eargs - _nsemi + 1, "")
                table.insert(eflags, #eargs - _nsemi + 1, false)
              end
            end
          end
          if _ep2_on then _prof_acc("if_expand", _t_if0); _t_if0 = _now() end
          S._cur_node = seg.node
          take = eval_condition(eargs, eflags)
          if _ep2_on then _prof_acc("if_cond", _t_if0); _t_if0 = _now() end
        end
        if take then do_execute_nodes(nodes, seg.lo, seg.hi); break end
      end
      i = endif_idx + 1
    elseif cmd == "foreach" then
      local _t_nr0 = _ep2_on and _now() or 0
      local var = expand_vars(tostring(node.args[1] or ""))
      local end_idx = _find_end(nodes, i, hi, "foreach", "endforeach")
      if not end_idx then error("foreach without endforeach at " .. node.file .. ":" .. node.line) end
      if _ep2_on then _prof_acc("near_scan", _t_nr0); _ep2_n.near_scan = _ep2_n.near_scan + 1 end
      -- forms: foreach(var items...) / foreach(var RANGE a b [step]) / foreach(var IN LISTS l1 l2) / foreach(var IN ITEMS ...)
      local items = {}
      local a2 = node.args[2]
      -- helper: structural foreach error with CMake wording
      local function foreach_error(msg)
        error("CMake Error at " .. basename(tostring(node.file)) .. ":" .. tostring(node.line) .. " (foreach):\n  " .. msg, 0)
      end
      local function _loop_snap(name)
        local _cs = cur_scope()
        return {had = _scope_has_own(_cs, name), val = _cs[name], visible = get_var(name)}
      end
      local function _loop_restore(name, snap)
        if policy_old("CMP0124") then
          _scope_set(cur_scope(), name, snap.visible ~= nil and snap.visible or "")
        elseif snap.had then
          _scope_set(cur_scope(), name, snap.val)
        else
          _scope_set(cur_scope(), name, _UNDEF)
        end
      end
      local _leg_snap = _loop_snap(var)
      if a2 == "RANGE" then
        local function _range_int(tok)
          local _n = tonumber(tok)
          if _n == nil or not tostring(tok):match("^-?%d+$") then
            foreach_error("foreach Invalid integer: '" .. tostring(tok) .. "'")
          end
          if #tostring(tok):gsub("^%-", "") > 10 then
            foreach_error("foreach Integer out of range: '" .. tostring(tok) .. "'")
          end
          return math.floor(_n)
        end
        local a, b, step
        local _ra = {}
        for _k = 3, #node.args do _ra[#_ra+1] = expand_vars(tostring(node.args[_k])) end
        if _ra[2] == nil then
          a = 0; b = _range_int(_ra[1]); step = 1
        else
          a = _range_int(_ra[1]); b = _range_int(_ra[2]); step = _ra[3] ~= nil and ((#_ra > 3) and foreach_error("foreach called with incorrect range specification: start " .. a .. ", stop " .. b .. ", step " .. step) or _range_int(_ra[3])) or 1
        end
        if step == 0 or (step > 0 and a > b) or (step < 0 and a < b) then
          foreach_error("foreach called with incorrect range specification: start " .. tostring(a) .. ", stop " .. tostring(b) .. ", step " .. tostring(step))
        end
        local vals = {}
        if step > 0 then for v = a, b, step do vals[#vals+1] = {v} end
        else for v = a, b, step do vals[#vals+1] = {v} end end
        items = vals
      elseif a2 == "IN" or (function() for _k = 2, #node.args do if node.args[_k] == "IN" then return true end end return false end)() then
        -- multi-variable / sectioned form
        local in_idx = nil
        for _k = 2, #node.args do if node.args[_k] == "IN" then in_idx = _k; break end end
        local loop_vars = {}
        for _k = 1, in_idx - 1 do loop_vars[#loop_vars+1] = expand_vars(tostring(node.args[_k])) end
        -- parse sections
        local sections = {}
        local cur_mode = nil
        for _k = in_idx + 1, #node.args do
          local _tok = node.args[_k]
          if _tok == "ITEMS" or _tok == "LISTS" or _tok == "ZIP_LISTS" then
            cur_mode = _tok; sections[#sections+1] = {mode = cur_mode, toks = {}}
          elseif cur_mode then
            sections[#sections].toks[#sections[#sections].toks + 1] = _tok
          end
        end
        local has_zip = false; local has_other = false
        for _, s in ipairs(sections) do if s.mode == "ZIP_LISTS" then has_zip = true else has_other = true end end
        if has_zip and has_other then
          foreach_error("ZIP_LISTS can not be used with LISTS or ITEMS")
        end
        if not has_zip and #loop_vars > 1 then
          foreach_error("ITEMS or LISTS require exactly one iteration variable")
        end
        if has_zip then
          -- collect zip list var names (expand tokens, each resulting piece is a var name)
          local zip_names = {}
          for _, s in ipairs(sections) do
            if s.mode == "ZIP_LISTS" then
              for _, _tk in ipairs(s.toks) do
                local _ex = expand_vars(tostring(_tk))
                for _part in tostring(_ex):gmatch("[^;]+") do if _part ~= "" then zip_names[#zip_names+1] = _part end end
              end
            end
          end
          if #loop_vars > 1 and #zip_names ~= #loop_vars then
            foreach_error("Expected " .. #loop_vars .. " list variables, but given " .. #zip_names)
          end
          local lists = {}
          local maxlen = 0
          for _, _nm in ipairs(zip_names) do
            local _lst = list_of(get_var(_nm))
            lists[#lists+1] = _lst
            if #_lst > maxlen then maxlen = #_lst end
          end
          local _zip_names_all = {}
          for _, _lv in ipairs(loop_vars) do _zip_names_all[#_zip_names_all + 1] = _lv end
          if #loop_vars == 1 then
            for _li = 1, #zip_names do _zip_names_all[#_zip_names_all + 1] = loop_vars[1] .. "_" .. (_li - 1) end
          end
          local _zip_snaps = {}
          for _, _nm in ipairs(_zip_names_all) do _zip_snaps[_nm] = _loop_snap(_nm) end
          local tuples = {}
          for _idx = 1, maxlen do
            local _tuple = {vars = {}}
            if #loop_vars == 1 then
              _tuple.vars[loop_vars[1]] = (lists[1] and lists[1][_idx]) or ""
              for _li, _lst in ipairs(lists) do _tuple.vars[loop_vars[1] .. "_" .. (_li - 1)] = _lst[_idx] or "" end
            else
              for _li, _vname in ipairs(loop_vars) do _tuple.vars[_vname] = (lists[_li] and lists[_li][_idx]) or "" end
            end
            tuples[#tuples+1] = _tuple
          end
          for _, _tup in ipairs(tuples) do
            for _vn, _vv in pairs(_tup.vars) do _scope_set(cur_scope(), _vn, _vv) end
            _tup._had = {}
            for _vn in pairs(_tup.vars) do _tup._had[_vn] = true end
            local ok2, res2 = pcall(do_execute_nodes, nodes, i + 1, end_idx - 1)
            if not ok2 then
              if tostring(res2):find("__BREAK__", 1, true) then break end
              if tostring(res2):find("__CONTINUE__", 1, true) then
              elseif tostring(res2):find("__RETURN__", 1, true) then return "__RETURN__"
              else error(res2) end
            end
          end
          for _, _nm in ipairs(_zip_names_all) do _loop_restore(_nm, _zip_snaps[_nm]) end
          i = end_idx + 1
          goto continue_foreach
        end
        -- ITEMS/LISTS sequential single-var
        local seq = {}
        for _, s in ipairs(sections) do
          if s.mode == "ITEMS" then
            for _ti, _tk in ipairs(s.toks) do
              local _ex = expand_vars(tostring(_tk))
              local _qidx = nil
              for _k2 = in_idx + 1, #node.args do
                if node.args[_k2] == _tk then _qidx = _k2; break end
              end
              local _quoted_tok = _qidx ~= nil and node.qflags and node.qflags[_qidx]
              if _ex == "" then
                if _quoted_tok then seq[#seq+1] = "" end
              else
                for _, _part in ipairs(list_of(_ex)) do if _part ~= "" then seq[#seq+1] = _part end end
              end
            end
          elseif s.mode == "LISTS" then
            for _, _tk in ipairs(s.toks) do
              local _ex = expand_vars(tostring(_tk))
              for _nm in tostring(_ex):gmatch("[^;]+") do
                if _nm ~= "" then for _, _it in ipairs(list_of(get_var(_nm))) do seq[#seq+1] = _it end end
              end
            end
          end
        end
        local _seq_snap = _loop_snap(loop_vars[1] or var)
        for _, _item in ipairs(seq) do
          _scope_set(cur_scope(), loop_vars[1] or var, _item)
          local ok2, res2 = pcall(do_execute_nodes, nodes, i + 1, end_idx - 1)
          if not ok2 then
            if tostring(res2):find("__BREAK__", 1, true) then break end
            if tostring(res2):find("__CONTINUE__", 1, true) then
            elseif tostring(res2):find("__RETURN__", 1, true) then return "__RETURN__"
            else error(res2) end
          end
        end
        _loop_restore(loop_vars[1] or var, _seq_snap)
        i = end_idx + 1
        goto continue_foreach
      else
        for k = 2, #node.args do
          local _bracket = node.qflags and node.qflags[k] == "bracket"
          local v = _bracket and tostring(node.args[k]) or restore_protected(expand_vars(tostring(node.args[k])))
          local _quoted = node.qflags and node.qflags[k]
          if _quoted then
            items[#items+1] = {v}
          elseif v ~= "" then
            -- Plain semicolons split; \; stays inside one element.
            -- Legacy foreach drops empty elements (CMP0007 NEW).
            for _, _item in ipairs(list_of(v)) do
              if _item ~= "" then items[#items+1] = {_item} end
            end
          end
        end
      end
      for _, _tup in ipairs(items) do
        if type(_tup) == "table" then _scope_set(cur_scope(), var, _tup[1]) else _scope_set(cur_scope(), var, _tup) end
        local ok, res = pcall(do_execute_nodes, nodes, i + 1, end_idx - 1)
        if not ok then
          if tostring(res):find("__BREAK__", 1, true) then break end
          if tostring(res):find("__CONTINUE__", 1, true) then
          elseif tostring(res):find("__RETURN__", 1, true) then return "__RETURN__"
          else error(res) end
        end
      end
      _loop_restore(var, _leg_snap)
      i = end_idx + 1
      ::continue_foreach::
    elseif cmd == "block" then
      local function block_error(msg)
        error("CMake Error at " .. basename(tostring(node.file)) .. ":" .. tostring(node.line) .. " (block):\n  " .. msg, 0)
      end
      -- expand args (vars only, once)
      local bargs = {}
      for _, a in ipairs(node.args) do bargs[#bargs+1] = expand_vars(tostring(a)) end
      local scope_for = nil; local propagate = {}
      local bi = 1
      while bi <= #bargs do
        local a = bargs[bi]
        if a == "SCOPE_FOR" then
          if bargs[bi+1] == nil then
            error("CMake Error at " .. basename(tostring(node.file)) .. ":" .. tostring(node.line) .. " (block):\n  Error after keyword \"SCOPE_FOR\":\n\n    missing required value\n", 0)
          end
          scope_for = tostring(bargs[bi+1]):upper()
          if scope_for ~= "VARIABLES" and scope_for ~= "POLICIES" and scope_for ~= "FUNCTIONS" then
            block_error("block SCOPE_FOR unsupported scope \"" .. tostring(bargs[bi+1]) .. "\"")
          end
          bi = bi + 2
        elseif a == "PROPAGATE" then
          bi = bi + 1
          while bi <= #bargs and bargs[bi] ~= "SCOPE_FOR" and bargs[bi] ~= "PROPAGATE" do
            propagate[#propagate+1] = bargs[bi]; bi = bi + 1
          end
        else
          block_error("block called with unsupported argument \"" .. tostring(a) .. "\"")
        end
      end
      local vars_scope = (scope_for == nil or scope_for == "VARIABLES")
      if #propagate > 0 and not vars_scope then
        block_error("block PROPAGATE cannot be specified without a new scope for VARIABLES")
      end
      -- find matching endblock
      local _t_nr3 = _ep2_on and _now() or 0
      local end_idx = _find_block_end(nodes, i, hi)
      if not end_idx then
        error("CMake Error at " .. basename(tostring(node.file)) .. ":" .. tostring(node.line) .. " (block):\n  Flow control statements are not properly nested.", 0)
      end
      if _ep2_on then _prof_acc("near_scan", _t_nr3); _ep2_n.near_scan = _ep2_n.near_scan + 1 end
      if nodes[end_idx].args and #nodes[end_idx].args > 0 then
        local _en = nodes[end_idx]
        local _txt = "CMake Warning (dev) in " .. basename(tostring(_en.file)) .. ":\n  A logical block closing on the line\n\n  " .. tostring(_en.file) .. ":" .. tostring(_en.line) .. " (endblock)\n\n  has unexpected arguments."
        local _inc = S._include_stack and S._include_stack[#S._include_stack]
        if _inc then _txt = _txt .. "\nCall Stack (most recent call first):\n  " .. basename(tostring(_inc.file)) .. ":" .. tostring(_inc.line) .. " (include)" end
        _txt = _txt .. "\nThis warning is for project developers.  Use -Wno-dev to suppress it."
        io.stderr:write(_txt .. "\n")
      end
      local policies_scope = (scope_for == nil or scope_for == "POLICIES")
      local functions_scope = (scope_for == nil or scope_for == "FUNCTIONS")
      local saved_policies = nil
      if policies_scope then
        saved_policies = {}
        for _k, _v in pairs(policy_states) do saved_policies[_k] = _v end
      end
      local saved_functions = nil
      if functions_scope then
        saved_functions = {}
        for _k, _v in pairs(functions) do saved_functions[_k] = _v end
      end
      if vars_scope then scopes[#scopes+1] = _scope_new(false); scopes[#scopes].__cfake_block_scope = true end
      local okb, resb = pcall(do_execute_nodes, nodes, i + 1, end_idx - 1)
      if vars_scope then
        if okb or tostring(resb):find("__BREAK__", 1, true) or tostring(resb):find("__CONTINUE__", 1, true) then
          local par = scopes[#scopes - 1]
          if par then
            for _, _vn in ipairs(propagate) do
              local _vv = _scope_visible(_vn)
              if _vv ~= nil then _scope_set(par, _vn, _vv) else _scope_del(par, _vn) end
            end
          end
        end
        table.remove(scopes)
      end
      if policies_scope then policy_states = saved_policies end
      if functions_scope then
        for _k in pairs(functions) do if saved_functions[_k] == nil then functions[_k] = nil end end
        for _k, _v in pairs(saved_functions) do functions[_k] = _v end
      end
      if not okb then error(resb) end
      i = end_idx + 1
    elseif cmd == "while" then
      local _t_nr1 = _ep2_on and _now() or 0
      local end_idx = _find_end(nodes, i, hi, "while", "endwhile")
      if not end_idx then error("while without endwhile") end
      if _ep2_on then _prof_acc("near_scan", _t_nr1); _ep2_n.near_scan = _ep2_n.near_scan + 1 end
      local guard = 0
      while true do
        guard = guard + 1; if guard > 100000 then error("while loop limit exceeded") end
        local eargs = {}
        local eflags = {}
        for _ai, a in ipairs(node.args) do
          local _bracket = node.qflags and node.qflags[_ai] == "bracket"
          local _exp = _bracket and tostring(a) or expand_vars(restore_protected(tostring(a)))
          local _quoted = node.qflags and node.qflags[_ai]
          if _exp == "" and not _quoted then
            -- drop empty unquoted expansion entirely
          elseif _quoted then
            eargs[#eargs+1] = _exp; eflags[#eargs] = true
          else
            for _item in _exp:gmatch("[^;]+") do
              eargs[#eargs+1] = _item; eflags[#eargs] = false
            end
          end
        end
        if not eval_condition(eargs, eflags) then break end
        local ok, res = pcall(do_execute_nodes, nodes, i + 1, end_idx - 1)
        if not ok then
          if tostring(res):find("__BREAK__", 1, true) then break end
          if tostring(res):find("__CONTINUE__", 1, true) then
          elseif tostring(res):find("__RETURN__", 1, true) then return "__RETURN__"
          else error(res) end
        end
      end
      i = end_idx + 1
    elseif cmd == "function" or cmd == "macro" then
      local fname = node.args[1]
      local params = {}
      for k = 2, #node.args do params[#params+1] = node.args[k] end
      local endcmd = cmd == "function" and "endfunction" or "endmacro"
      local _t_nr2 = _ep2_on and _now() or 0
      local end_idx = _find_end(nodes, i, hi, cmd, endcmd)
      if not end_idx then error(cmd .. " without " .. endcmd) end
      if _ep2_on then _prof_acc("near_scan", _t_nr2); _ep2_n.near_scan = _ep2_n.near_scan + 1 end
      local _fname_l = tostring(fname):lower()
      if functions[_fname_l] then functions["_" .. _fname_l] = functions[_fname_l] end
      functions[_fname_l] = {params = params, lo = i + 1, hi = end_idx - 1, nodes = nodes, is_macro = (cmd == "macro"), name = fname}
      if functions[_fname_l] and functions["_" .. _fname_l] then functions[_fname_l]._prev = functions["_" .. _fname_l] end
      i = end_idx + 1
    elseif cmd == "endfunction" or cmd == "endmacro" or cmd == "endif" or cmd == "endforeach" or cmd == "endwhile" or cmd == "else" or cmd == "elseif" or cmd == "endblock" then
      error("CMake Error at " .. basename(tostring(node.file)) .. ":" .. tostring(node.line) .. " (" .. tostring(node.orig) .. "):\n  Flow control statements are not properly nested.", 0)
    elseif cmd == "return" then
      if _ep2_on then _prof_pop() end
      error("__RETURN__")
    elseif cmd == "break" then
      if _ep2_on then _prof_pop() end
      error("__BREAK__")
    elseif cmd == "continue" then
      if _ep2_on then _prof_pop() end
      error("__CONTINUE__")
    else
      local _t_exp0 = _ep2_on and _now() or 0
      -- regular command: expand ${} (not genex, except genex kept for target contexts)
      -- Unquoted list expansions split into multiple arguments (CMake semantics),
      -- except inside $<...> genex nesting and for protected \001 semicolons (quoted).
      local eargs = {}
      for _ai, a in ipairs(node.args) do
        -- Unquoted parens reach ordinary commands as arguments.
        -- Only if, elseif and while consume parens as grouping.
          if node.qflags and node.qflags[_ai] == "bracket" then
            eargs[#eargs+1] = tostring(a)
          elseif node.qflags and node.qflags[_ai] then
            eargs[#eargs+1] = restore_protected(expand_vars(tostring(a)))
          else
          local expanded = expand_vars(tostring(a))
          local depth, cur = 0, ""
          local _pieces = {}
          local function flush_piece()
            _pieces[#_pieces+1] = cur
            cur = ""
          end
          local i2 = 1
          while i2 <= #expanded do
            local ch = expanded:sub(i2, i2)
            if ch == "$" and expanded:sub(i2 + 1, i2 + 1) == "<" then depth = depth + 1; cur = cur .. "$<"; i2 = i2 + 2
            elseif ch == ">" and depth > 0 then depth = depth - 1; cur = cur .. ch; i2 = i2 + 1
            elseif ch == "\\" and expanded:sub(i2 + 1, i2 + 1) == ";" and depth == 0 then cur = cur .. ";"; i2 = i2 + 2
            elseif ch == ";" and depth == 0 then flush_piece(); i2 = i2 + 1
            else cur = cur .. ch; i2 = i2 + 1 end
          end
          flush_piece()
          if expanded == "" then
            eargs[#eargs+1] = "\001EMPTY\001"
          end
          if expanded ~= "" then
            -- drop single leading/trailing empty pieces from boundary separators; keep interior empties
            if #_pieces > 1 and _pieces[1] == "" then table.remove(_pieces, 1) end
            if #_pieces > 1 and _pieces[#_pieces] == "" then _pieces[#_pieces] = nil end
            for _, _pc in ipairs(_pieces) do eargs[#eargs+1] = _pc end
          end
          end
      end
      if _ep2_on then _prof_acc("expand_tok", _t_exp0) end
      local _t_call0 = _ep2_on and _now() or 0
      -- dispatch
      if cmd ~= "set" and cmd ~= "list" then
        for _ei = 1, #eargs do if eargs[_ei] == "\001EMPTY\001" then eargs[_ei] = "" end end
      end
      S._prof_counts.cmds = S._prof_counts.cmds + 1
      S._cur_node = node
      if not commands[cmd] and not functions[cmd] then
        local _ab = nil
        if cmd:sub(-6) == "__prev" then _ab = cmd:sub(1, -7)
        elseif cmd:sub(-9) == "__generic" then _ab = cmd:sub(1, -10) end
        if _ab and _ab ~= "" and functions["_" .. _ab] then functions[cmd] = functions["_" .. _ab] end
      end
      local _ufn = functions[cmd]
      local fn = _ufn or commands[cmd]
      if fn and not _ufn then
        local _dok, _dres = pcall(commands[cmd], eargs, node)
        if not _dok and tostring(_dres) ~= "__MATH_ERROR__" then error(_dres, 0) end
      elseif fn then
        -- user function/macro call: an unquoted empty expansion is
        -- a real empty argument here. Convert the sentinel so
        -- ARGV/ARGN and PARSE_ARGV see "" like upstream.
        for _ei = 1, #eargs do if eargs[_ei] == "\001EMPTY\001" then eargs[_ei] = "" end end
        local f = fn
        local saved = {}
        local _ts_body = f.transpiled and f.body
        local ok, res
        if _ts_body then
          local _ok9, _res9 = pcall(f.body, eargs, node)
          if not _ok9 and not tostring(_res9):find("__RETURN__", 1, true) and not tostring(_res9):find("__CONTINUE__$", 1, true) and not tostring(_res9):find("__BREAK__$", 1, true) then error(_res9, 0) end
          if not _ok9 and (tostring(_res9):find("__CONTINUE__$") or tostring(_res9):find("__BREAK__$")) then error(_res9, 0) end
        else
        local push_scope = not f.is_macro
        if push_scope then scopes[#scopes+1] = _scope_new(true) end
        if os.getenv("CFAKE_DEBUG_SCOPES") then io.stderr:write("SCOPEDBG call " .. tostring(f.name) .. " depth=" .. tostring(#scopes) .. " startIdx=" .. tostring(cur_scope()["startIdx"]) .. "\n") end
        local sc = cur_scope()
        if not f.is_macro then
          local _defnode = f.defnode or (f.nodes and f.nodes[f.lo - 1])
          _scope_set(sc, "CMAKE_CURRENT_FUNCTION", f.name)
          if _defnode then
            _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_FILE", _defnode.file)
            _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_DIR", dirname(tostring(_defnode.file)))
            _scope_set(sc, "CMAKE_CURRENT_FUNCTION_LIST_LINE", tostring(_defnode.line))
          end
        end
        if f.is_macro then
          -- Save caller values of macro params. Macro params live in the
          -- caller scope, so a nested macro reusing a param name must not
          -- clobber the outer value after it returns.
          saved = {}
          saved["__seq0"] = _write_seq; saved["__plain_argv"] = rawget(sc, "_argv"); saved["__plain_argc"] = rawget(sc, "_argc_params")
          local function _msnap(_nm)
            return {had = _scope_has_own(sc, _nm), val = sc[_nm]}
          end
          for _, pname in ipairs(f.params) do
            saved[pname] = _msnap(pname)
          end
          saved["ARGC"] = S._msnap_lazy(sc, "ARGC")
          saved["ARGV"] = S._msnap_lazy(sc, "ARGV")
          saved["ARGN"] = S._msnap_lazy(sc, "ARGN")
          for _ai2 = 0, #eargs - 1 do
            local _k = "ARGV" .. _ai2
            saved[_k] = S._msnap_lazy(sc, _k)
          end
          saved["ARGV0"] = S._msnap_lazy(sc, "ARGV0")
        end
        for idx, pname in ipairs(f.params) do _scope_set(sc, pname, eargs[idx]) end
        local _macro_frame = nil
        if f.is_macro then
          _macro_frame = {}
          for idx, pname in ipairs(f.params) do _macro_frame[pname] = eargs[idx] end
          S._macro_bindings = S._macro_bindings or {}
          S._macro_bindings[#S._macro_bindings+1] = _macro_frame
        end
        -- Function bodies read their parameters as variables. A macro
        -- frame with a colliding parameter name must not substitute
        -- into the function body. Suspend macro bindings while a
        -- function body runs and restore them on return.
        local _saved_macro_bindings = nil
        if not f.is_macro and S._macro_bindings and #S._macro_bindings > 0 then
          _saved_macro_bindings = S._macro_bindings
          S._macro_bindings = {}
        end
        sc._argv = eargs; sc._argc_params = #(f.params)
        -- also ${fname}_ARGC style not needed
        S._call_stack = S._call_stack or {}
        S._call_stack[#S._call_stack+1] = node
        S._argv_stack = S._argv_stack or {}
        S._argv_stack[#S._argv_stack+1] = {argc = #eargs, argv = eargs}
        if f.is_macro then S._macro_depth = (S._macro_depth or 0) + 1 end
        local _saved_fn_dir_scope = S._fn_dir_scope
        if not f.is_macro then S._fn_dir_scope_stack = S._fn_dir_scope_stack or {}; S._fn_dir_scope_stack[#S._fn_dir_scope_stack+1] = #scopes - 1; S._fn_dir_scope = #scopes - 1 end
        if _ep2_on then _prof_acc("call_setup", _t_call0); _ep2_n.call_setup = _ep2_n.call_setup + 1 end
        if f.transpiled and f.body then ok, res = pcall(f.body, eargs, node) else ok, res = pcall(do_execute_nodes, f.nodes, f.lo, f.hi) end
        if S._fn_dir_scope_stack and #S._fn_dir_scope_stack > 0 then S._fn_dir_scope_stack[#S._fn_dir_scope_stack] = nil end
        S._fn_dir_scope = _saved_fn_dir_scope
        if f.is_macro then S._macro_depth = (S._macro_depth or 1) - 1 end
        if _saved_macro_bindings then S._macro_bindings = _saved_macro_bindings end
        if _macro_frame and S._macro_bindings then S._macro_bindings[#S._macro_bindings] = nil end
        S._argv_stack[#S._argv_stack] = nil
        S._call_stack[#S._call_stack] = nil
        if f.is_macro and saved then
          -- Upstream macro parameters are substituted textually at the
          -- call site. The parameter NAME never becomes a variable the
          -- body reads directly: ${param} expands to the argument text,
          -- then to that variable's value. Nested calls rebind the same
          -- names. On return, restore the outer BINDINGS (argument
          -- texts), but keep body writes to out-var variables.
          -- Implementation: for each param, if the body overwrote the
          -- param variable itself with something other than its bound
          -- argument text AND other than the pre-call caller value,
          -- legacy code relied on the write through ${param} to the
          -- out-var, not on the param variable. Restoring bindings is
          -- therefore safe: set(${param} X) wrote variable named by the
          -- bound text, which stays untouched here.
          -- ARGV/ARGC restore to pre-call values for CPA nesting.
          local _msc = cur_scope()
          -- Restore pre-call values for parameter names whose binding
          -- clobbered a caller variable, EXCEPT self-named out-var
          -- calls (earg text equals param name, the Qt macro style):
          -- there the body writes the caller variable itself through
          -- ${param} and the result must persist.
          for _idx2, _pn2 in ipairs(f.params) do
            if eargs[_idx2] ~= _pn2 then
              local _sv = saved[_pn2]
              if _sv then
                if _sv.had then _scope_set(_msc, _pn2, _sv.val) else _scope_del(_msc, _pn2) end
              end
            end
          end
          for _k, _sv in pairs(saved) do
            if _k == "ARGC" or _k == "ARGV" or _k == "ARGN" or _k == "ARGV0" or _k:match("^ARGV%d+$") then
              if _sv.own then _scope_set(_msc, _k, _sv.val) else S._hist_truncate(_msc, _k, saved["__seq0"]) end
            end
          end
          _msc._argv = saved["__plain_argv"]; _msc._argc_params = saved["__plain_argc"]
        end
        if os.getenv("CFAKE_DEBUG_SCOPES") then io.stderr:write("SCOPEDBG ret " .. tostring(f.name) .. " depth=" .. tostring(#scopes) .. " startIdx=" .. tostring(cur_scope()["startIdx"]) .. "\n") end
        if push_scope then table.remove(scopes) end
        end
        if (not _ts_body) and (not ok) then
          if tostring(res):find("__CONTINUE__$") or tostring(res):find("__BREAK__$") then
            error(res, 0)
          elseif tostring(res):find("__RETURN__", 1, true) then
            if f.is_macro then error(tostring(res), 0) end
          else
            local _res = tostring(res)
            if _res:find("CMake Error at ", 1, true) and node then
              local _frame = "\n  " .. basename(tostring(node.file)) .. ":" .. tostring(node.line) .. " (" .. tostring(node.orig) .. ")"
              if _res:find("Call Stack", 1, true) then _res = _res .. _frame else _res = _res .. "\nCall Stack (most recent call first):" .. _frame end
              error(_res, 0)
            else error(res) end
          end
        end
      else
        -- unknown command: try module-less fallback for common no-ops, else fatal with helpful message
        local noop = {cmake_file_api=1, cpack_add_component=1, cpack_add_install_type=1,
          define_property=1, get_directory_property=1, set_directory_properties=1,
          variable_watch=1, trace=1, write_file=1, set_package_properties=1, set_feature_info=1, configure_package_config_file=1,
          include_regular_expression=1, include_guard=1, mark_as_advanced=1}
        if cmd == "configure_package_config_file" then
          -- minimal: input output [INSTALL_DESTINATION ...] [PATH_VARS ...] [@ONLY]
          local input, output = eargs[1], eargs[2]
          if input and input:sub(1,1) ~= "/" and not file_exists(input) then
            local cand = cur_dir().src .. "/" .. input
            if file_exists(cand) then input = cand end
          end
          if output and output:sub(1,1) ~= "/" then output = cur_dir().bin .. "/" .. output end
          local data = read_all(input)
          if not data then fatal("configure_package_config_file: input file not found: " .. tostring(input)) end
          if data then
            local pathvars = {}
            local atonly = false
            for k = 3, #eargs do
              if eargs[k] == "PATH_VARS" then
                local _relmode = false
                for _k2 = 3, #eargs do if eargs[_k2] == "PACKAGE_RELATIVE" then _relmode = true end end
                for m = k + 1, #eargs do if eargs[m] == "INSTALL_DESTINATION" or eargs[m] == "@ONLY" or eargs[m] == "NO_SET_AND_CHECK_MACRO" or eargs[m] == "NO_CHECK_REQUIRED_COMPONENTS_MACRO" or eargs[m] == "PACKAGE_RELATIVE" then break end
                  local _pv = get_var(eargs[m]) or ""
                  if _relmode then
                    local _pfx = get_var("CMAKE_INSTALL_PREFIX") or ""
                    if _pfx ~= "" and _pv:sub(1, #_pfx + 1) == _pfx .. "/" then _pv = _pv:sub(#_pfx + 2) end
                  elseif _pv ~= "" and _pv:sub(1,1) ~= "/" and _pv:sub(1,2) ~= "$" then
                    _pv = "${PACKAGE_PREFIX_DIR}/" .. _pv:gsub("^/+", "")
                  end
                  set_var("PACKAGE_" .. eargs[m], _pv) end
              elseif eargs[k] == "@ONLY" then atonly = true end
            end
            write_all(output, substitute_config(data, true))
            gen_headers[#gen_headers+1] = tostring(output)
          end
        elseif cmd == "write_basic_package_version_file" then
          local outfile = eargs[1]; local ver = ""
          if outfile and tostring(outfile):sub(1,1) ~= "/" then outfile = cur_dir().bin .. "/" .. tostring(outfile) end
          for k = 2, #eargs do if eargs[k] == "VERSION" then ver = eargs[k+1] end end
          if ver == "" then ver = get_var("PROJECT_VERSION") or "" end
          local body = 'set(PACKAGE_VERSION "' .. ver .. '")\n'
            .. 'if("${PACKAGE_VERSION}" VERSION_LESS "${PACKAGE_FIND_VERSION}")\n  set(PACKAGE_VERSION_COMPATIBLE FALSE)\nelse()\n  set(PACKAGE_VERSION_COMPATIBLE TRUE)\n  if("${PACKAGE_VERSION}" VERSION_EQUAL "${PACKAGE_FIND_VERSION}")\n    set(PACKAGE_VERSION_EXACT TRUE)\n  endif()\nendif()\n'
          write_all(outfile, body)
        elseif cmd == "feature_summary" then
        elseif cmd == "cmake_host_system_information" then
          local _resvar, _query = nil, nil
          for _hi = 1, #eargs do
            if eargs[_hi] == "RESULT" then _resvar = eargs[_hi + 1]
            elseif eargs[_hi] == "QUERY" then _query = eargs[_hi + 1] end
          end
          local _q = tostring(_query or ""):upper()
          local _val = nil
          if _q == "HAS_SSE2" then
            local _h = io.popen("grep -qm1 sse2 /proc/cpuinfo 2>/dev/null && echo 1 || echo 0")
            _val = _h and (_h:read("*l") or "0") or "0"; if _h then _h:close() end
          elseif _q == "HAS_SSE" then
            local _h = io.popen("grep -qm1 sse /proc/cpuinfo 2>/dev/null && echo 1 || echo 0")
            _val = _h and (_h:read("*l") or "0") or "0"; if _h then _h:close() end
          elseif _q == "HOSTNAME" then
            local _h = io.popen("hostname 2>/dev/null")
            _val = _h and (_h:read("*l") or "") or ""; if _h then _h:close() end
          elseif _q == "OS_NAME" then _val = get_var("CMAKE_HOST_SYSTEM_NAME") or "Linux"
          elseif _q == "OS_RELEASE" then _val = get_var("CMAKE_HOST_SYSTEM_VERSION") or ""
          elseif _q == "OS_VERSION" then _val = get_var("CMAKE_HOST_SYSTEM_VERSION") or ""
          elseif _q == "PROCESSOR_DESCRIPTION" then _val = get_var("CMAKE_HOST_SYSTEM_PROCESSOR") or ""
          elseif _q == "PROCESSOR_NAME" then _val = get_var("CMAKE_HOST_SYSTEM_PROCESSOR") or ""
          elseif _q == "NUMBER_OF_LOGICAL_CORES" or _q == "NUMBER_OF_PHYSICAL_CORES" then
            local _h = io.popen("nproc 2>/dev/null")
            _val = _h and (_h:read("*l") or "1") or "1"; if _h then _h:close() end
            _val = tostring(_val):gsub("%s+$", "")
          elseif _q == "TOTAL_PHYSICAL_MEMORY" then _val = "0"
          elseif _q == "AVAILABLE_PHYSICAL_MEMORY" then _val = "0"
          elseif _q == "TOTAL_VIRTUAL_MEMORY" then _val = "0"
          elseif _q == "AVAILABLE_VIRTUAL_MEMORY" then _val = "0"
          else _val = ""
          end
          if _resvar then set_var(tostring(_resvar), tostring(_val or "")) end
        elseif noop[cmd] then
        elseif cmd == "cmake_language" then
          local _cl1 = tostring(eargs[1] or ""):upper()
          local _cl2 = tostring(eargs[2] or ""):upper()
          if _cl1 == "DEFER" and (_cl2 == "CALL" or _cl2 == "ID_VAR") then
            -- DEFER [DIRECTORY dir] CALL command [args...]
            local _di = 3
            local _ddir = nil
            local _dargs = {}
            local _idvar = nil
            if _cl2 == "ID_VAR" then
              _idvar = tostring(eargs[3] or "")
              _di = 4
            elseif tostring(eargs[3] or ""):upper() == "ID_VAR" then
              _idvar = tostring(eargs[4] or "")
              _di = 5
            elseif tostring(eargs[3] or ""):upper() == "DIRECTORY" then
              _ddir = tostring(eargs[4] or "")
              _di = 5
              if tostring(eargs[_di] or ""):upper() == "ID_VAR" then
                _idvar = tostring(eargs[_di + 1] or "")
                _di = _di + 2
              end
            end
            if tostring(eargs[_di] or ""):upper() == "CALL" then _di = _di + 1 end
            if _idvar and _idvar ~= "" then set_var(_idvar, "__cfake_defer_0") end
            if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACEDEFERREG cmd=[" .. tostring(eargs[_di] or "") .. "] curdir=" .. tostring(cur_dir() and cur_dir().src) .. " scope_cur=" .. tostring(get_var("CMAKE_CURRENT_SOURCE_DIR")) .. " listdir=" .. tostring(get_var("CMAKE_CURRENT_LIST_DIR")) .. "\n") end
            local _dcmd = tostring(eargs[_di] or ""):lower()
            for _k = _di + 1, #eargs do _dargs[#_dargs+1] = eargs[_k] end
            local _dfn = functions[_dcmd] or commands[_dcmd]
            if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACEDEFERREG2 cmd=[" .. tostring(eargs[_di] or "") .. "] fn=" .. tostring(_dfn and (_dfn.name or type(_dfn))) .. "\n") end
            if _dfn then
              -- Resolve target directory record for DIRECTORy form.
              local _tdir = cur_dir()
              if _ddir and _ddir ~= "" then
                local _found = nil
                for _, _dr in ipairs(dir_stack) do
                  if _dr.src == _ddir then _found = _dr; break end
                end
                _tdir = _found or _tdir
              end
              local _drec = {src = _tdir.src, bin = _tdir.bin, defines = _tdir.defines, includes = _tdir.includes, link_libs = _tdir.link_libs, compile_opts = _tdir.compile_opts, link_opts = _tdir.link_opts, linkdirs = _tdir.linkdirs, dir_props = _tdir.dir_props}
              deferred_calls[#deferred_calls+1] = {fn = _dfn, args = _dargs, is_macro = (functions[_dcmd] and functions[_dcmd].is_macro) or false, dir = _drec, scope = cur_scope()}
            end
          elseif _cl1 == "CALL" then
            local _ccmd = tostring(eargs[2] or ""):lower()
            local _cargs = {}
            for _k = 3, #eargs do _cargs[#_cargs+1] = eargs[_k] end
            local _cfn = functions[_ccmd]
            if _cfn then
              if _cfn.is_macro then
                local _saved2 = {}
                local _sc2 = cur_scope()
                for _, _pn in ipairs(_cfn.params) do _saved2[_pn] = {had = _sc2[_pn] ~= nil, val = _sc2[_pn]} end
                for _idx3, _pn in ipairs(_cfn.params) do _sc2[_pn] = _cargs[_idx3] end
                local _mframe = {}
                for _idx3, _pn in ipairs(_cfn.params) do _mframe[_pn] = _cargs[_idx3] end
                S._macro_bindings = S._macro_bindings or {}
                S._macro_bindings[#S._macro_bindings+1] = _mframe
                S._macro_depth = (S._macro_depth or 0) + 1
                local _ok3, _res3 = pcall(do_execute_nodes, _cfn.nodes, _cfn.lo, _cfn.hi)
                S._macro_depth = (S._macro_depth or 1) - 1
                S._macro_bindings[#S._macro_bindings] = nil
                for _pn, _sv in pairs(_saved2) do
                  if _cargs[_pn] ~= _pn then
                    if _sv.had then _sc2[_pn] = _sv.val else _sc2[_pn] = nil end
                  end
                end
                if not _ok3 and not tostring(_res3):find("__RETURN__", 1, true) then error(_res3) end
              else
                scopes[#scopes+1] = _scope_new(true)
                local _sc3 = cur_scope()
                for _idx3, _pn in ipairs(_cfn.params) do _scope_set(_sc3, _pn, _cargs[_idx3]) end
                _sc3._argv = _cargs; _sc3._argc_params = #(_cfn.params)
                local _savedfb = S._fn_dir_scope
                S._fn_dir_scope_stack = S._fn_dir_scope_stack or {}; S._fn_dir_scope_stack[#S._fn_dir_scope_stack+1] = #scopes - 1
                S._fn_dir_scope = #scopes - 1
                local _ok4, _res4 = pcall(do_execute_nodes, _cfn.nodes, _cfn.lo, _cfn.hi)
                if S._fn_dir_scope_stack and #S._fn_dir_scope_stack > 0 then S._fn_dir_scope_stack[#S._fn_dir_scope_stack] = nil end
                S._fn_dir_scope = _savedfb
                table.remove(scopes)
                if not _ok4 and not tostring(_res4):find("__RETURN__", 1, true) then error(_res4) end
              end
            elseif commands[_ccmd] then
              local _ok5, _res5 = pcall(commands[_ccmd], _cargs, node)
              if not _ok5 then error(_res5) end
            end
          elseif _cl1 == "EVAL" then
            if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE eval-code=[" .. tostring(eargs[3] or "") .. "] curdir=" .. tostring(cur_dir() and cur_dir().src) .. "\n") end
            local _code = nil
            for _i = 1, #eargs do if eargs[_i] == "CODE" then _code = eargs[_i + 1] end end
            if _code ~= nil then
              S._eval_counter = (S._eval_counter or 0) + 1
              local _tmp = (cur_dir().bin or CFAKE_BUILDDIR) .. "/CMakeFiles/cfake-eval-" .. tostring(S._eval_counter) .. ".cmake"
              do local _mh = io.popen("mkdir -p -- '" .. dirname(_tmp):gsub("'", "'\\''") .. "'"); if _mh then _mh:close() end end
              local _tf = io.open(_tmp, "w"); if _tf then _tf:write(_code); _tf:close() end
              read_cache_invalidate(_tmp)
              local _enodes = parse_file(_tmp)
              local _eok, _eres = pcall(do_execute_nodes, _enodes, 1, #_enodes)
              if not _eok and not tostring(_eres):find("__RETURN__", 1, true) then error(_eres) end
            end
          end
        else
          error("cfake: unknown command '" .. node.orig .. "' at " .. node.file .. ":" .. node.line)
        end
      end
    if _ep2_on then _prof_pop() end
      i = i + 1
    end
  end
  return nil
end
S.execute_nodes = do_execute_nodes

-- ============ include / add_subdirectory / find_package ============
local function find_module_file(name)
  -- name may contain / path or plain module name
  local mp = list_of(get_var("CMAKE_MODULE_PATH"))
  local dirs = {}
  -- cfake's own modules first: stubs and probe Find modules shadow
  -- upstream copies so package scripts get cfake behaviour unless the
  -- project explicitly prepends CMAKE_MODULE_PATH.
  dirs[#dirs+1] = CFAKE_SHARE .. "/modules"
  for _, d in ipairs(mp) do dirs[#dirs+1] = d end
  do
    local _croot = get_var("CMAKE_ROOT")
    if _croot and _croot ~= "" then dirs[#dirs+1] = tostring(_croot) .. "/Modules" end
    if not S._sys_module_dirs then
      S._sys_module_dirs = {}
      local _seen_sd = {}
      local _found_sd = {}
      for _, _pat in ipairs({"/usr/share/cmake/Modules", "/usr/share/cmake-*/Modules"}) do
        for _, _ln in ipairs(ls_glob(_pat)) do if _ln ~= "" and not _seen_sd[_ln] then _seen_sd[_ln] = true; _found_sd[#_found_sd+1] = _ln end end
      end
      S._sys_module_dirs = _found_sd
    end
    for _, _ln in ipairs(S._sys_module_dirs) do dirs[#dirs+1] = _ln end
  end
  if name:find("/", 1, true) then
    -- Absolute include of a CMake-bundled helper module (for example
    -- FindCurses does include(${CMAKE_CURRENT_LIST_DIR}/CheckLibraryExists.cmake)):
    -- prefer cfake's stub/native module when one exists, so real CMake macros
    -- do not override native check_* commands.
    local _ndir = dirname(name)
    for _, _sd in ipairs(S._sys_module_dirs or {}) do
      if _ndir == _sd then
        local _rc = CFAKE_SHARE .. "/modules/" .. basename(name)
        if file_exists(_rc) then return _rc end
        break
      end
    end
    -- relative include like cmake/GNUInstallDirs.cmake or ./Foo.cmake : try cwd src then as-is
    local candidates = {name, cur_dir().src .. "/" .. name, CFAKE_SRCDIR .. "/" .. name,
                        CFAKE_SHARE .. "/modules/" .. name, CFAKE_SHARE .. "/modules/" .. name .. ".cmake"}
    for _, d in ipairs(mp) do candidates[#candidates+1] = d .. "/" .. name; candidates[#candidates+1] = d .. "/" .. name .. ".cmake" end
    for _, c in ipairs(candidates) do if file_exists(c) then return c end end
    return nil
  end
  -- Internal/<name> modules ship under modules/Internal/; include(<name>) of those
  -- basenames resolves there as well (upstream Modules/<name> wraps Internal/).
  if name == "CheckLinkerFlag" or name == "CheckCompilerFlag" or name == "CheckSourceCompiles" or name == "CheckSourceRuns" then
    local _c = CFAKE_SHARE .. "/modules/Internal/" .. name .. ".cmake"
    if file_exists(_c) then return _c end
  end
  do
    local _cr = get_var("CMAKE_ROOT")
    if _cr and _cr ~= "" then
      dirs[#dirs+1] = tostring(_cr) .. "/Modules"
      dirs[#dirs+1] = tostring(_cr)
    end
  end
  for _, d in ipairs(dirs) do
    local cand = d .. "/" .. name .. ".cmake"
    if file_exists(cand) then return cand end
    local cand2 = d .. "/" .. name
    if file_exists(cand2) then return cand2 end
  end
  -- upstream also searches the current source dir for include(<file>) with
  -- an explicit .cmake/.txt name (e.g. include(CMakeFiles.txt))
  do
    local cand = cur_dir().src .. "/" .. name
    if file_exists(cand) then return cand end
    local cand2 = cur_dir().src .. "/" .. name .. ".cmake"
    if file_exists(cand2) then return cand2 end
  end
  return nil
end
S.find_module_file = find_module_file
local repl_find_fallback_fwd = nil
local included_guards = {}
local function do_include_file(path)
  S._include_count = (S._include_count or 0) + 1
  if os.getenv("CFAKE_PROFILE") and S._include_count % 200 == 0 then io.stderr:write("PROFILE includes=" .. tostring(S._include_count) .. " path=" .. tostring(path) .. "\n"); S._mem_report("includes" .. tostring(S._include_count)) end
  local _includer = S._cur_node
  S._include_stack = S._include_stack or {}
  S._include_paths = S._include_paths or {}
  if S._include_paths[path] then return end
  S._include_paths[path] = true
  S._policy_include_depth = (S._policy_include_depth or 0) + 1
  if _includer then S._include_stack[#S._include_stack + 1] = _includer end
  if os.getenv("CFAKE_TRACE_TARGETS") then local _cn = S._cur_node; io.stderr:write("TRACE include path=" .. tostring(path) .. " at " .. tostring(_cn and _cn.file) .. ":" .. tostring(_cn and _cn.line) .. "\n") end
  local _prev_list = get_var("CMAKE_CURRENT_LIST_FILE")
  local _prev_dir = get_var("CMAKE_CURRENT_LIST_DIR")
  local _prev_root_list = scopes[1].CMAKE_CURRENT_LIST_FILE
  local _prev_root_dir = scopes[1].CMAKE_CURRENT_LIST_DIR
  _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_FILE", path)
  _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_DIR", dirname(path))
  _scope_set(scopes[1], "CMAKE_CURRENT_LIST_FILE", path)
  _scope_set(scopes[1], "CMAKE_CURRENT_LIST_DIR", dirname(path))
  local nodes = parse_file(path)
  local ok, res = _ts_exec_file(nodes, path)
  S._include_paths = S._include_paths or {}
  S._include_paths[path] = nil
  if _includer and S._include_stack then S._include_stack[#S._include_stack] = nil end
  S._policy_include_depth = S._policy_include_depth - 1
  if _prev_list ~= nil then _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_FILE", _prev_list) else _scope_del(cur_scope(), "CMAKE_CURRENT_LIST_FILE") end
  if _prev_dir ~= nil then _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_DIR", _prev_dir) else _scope_del(cur_scope(), "CMAKE_CURRENT_LIST_DIR") end
  if _prev_root_list ~= nil then _scope_set(scopes[1], "CMAKE_CURRENT_LIST_FILE", _prev_root_list) else _scope_del(scopes[1], "CMAKE_CURRENT_LIST_FILE") end
  if _prev_root_dir ~= nil then _scope_set(scopes[1], "CMAKE_CURRENT_LIST_DIR", _prev_root_dir) else _scope_del(scopes[1], "CMAKE_CURRENT_LIST_DIR") end
  if not ok then
    if tostring(res):find("__RETURN__", 1, true) then return end
    local _res = tostring(res)
    if _res:find("CMake Error at ", 1, true) and _includer then
      local _frame = "\n  " .. basename(tostring(_includer.file)) .. ":" .. tostring(_includer.line) .. " (include)"
      if _res:find("Call Stack", 1, true) then
        _res = _res .. _frame
      else
        _res = _res .. "\nCall Stack (most recent call first):" .. _frame
      end
      error(_res, 0)
    end
    error(res)
  end
end
S._do_include_file = do_include_file
reg("include", function(args)
  local name = args[1]
  local optional = false; local result_var = nil
  for i = 2, #args do if args[i] == "OPTIONAL" then optional = true elseif args[i] == "RESULT_VARIABLE" then result_var = args[i+1] end end
  -- include(CPack/CTest) stubs. CPack writes CPackConfig.cmake
  -- (CPACK_* vars + install prefix) into the binary dir so the
  -- cpack tool can package without re-evaluating scripts.
  local base = basename(tostring(name)):gsub("%.cmake$", ""):lower()
  if base == "cpack" then
    local _bin = get_var("CMAKE_BINARY_DIR") or CFAKE_BUILDDIR or ""
    if _bin ~= "" then
      local _pname = get_var("PROJECT_NAME") or get_var("CMAKE_PROJECT_NAME") or ""
      local _pver = get_var("PROJECT_VERSION") or get_var("CMAKE_PROJECT_VERSION") or ""
      if _pver == "" then
        local _ma = get_var("CPACK_PACKAGE_VERSION_MAJOR") or get_var("PROJECT_VERSION_MAJOR") or ""
        local _mi = get_var("CPACK_PACKAGE_VERSION_MINOR") or get_var("PROJECT_VERSION_MINOR") or ""
        local _pa = get_var("CPACK_PACKAGE_VERSION_PATCH") or get_var("PROJECT_VERSION_PATCH") or ""
        if _ma ~= "" then
          _pver = tostring(_ma)
          if _mi ~= "" then _pver = _pver .. "." .. tostring(_mi) end
          if _pa ~= "" then _pver = _pver .. "." .. tostring(_pa) end
        end
      end
      local _sys = get_var("CMAKE_SYSTEM_NAME") or ""
      if _sys == "" then _sys = "Linux" end
      local _lines = {}
      local function _cpack_get(_k)
        local _v = get_var(_k)
        if _v == nil or _v == "" then
          if _k == "CPACK_PACKAGE_NAME" then _v = _pname
          elseif _k == "CPACK_PACKAGE_VERSION" then _v = _pver
          elseif _k == "CPACK_PACKAGE_VERSION_MAJOR" then _v = get_var("PROJECT_VERSION_MAJOR") or ""
          elseif _k == "CPACK_PACKAGE_VERSION_MINOR" then _v = get_var("PROJECT_VERSION_MINOR") or ""
          elseif _k == "CPACK_PACKAGE_VERSION_PATCH" then _v = get_var("PROJECT_VERSION_PATCH") or ""
          elseif _k == "CPACK_PACKAGE_FILE_NAME" then _v = _pname .. "-" .. _pver .. "-" .. _sys
          elseif _k == "CPACK_SYSTEM_NAME" or _k == "CPACK_TOPLEVEL_TAG" then _v = _sys
          elseif _k == "CPACK_PACKAGE_INSTALL_DIRECTORY" then _v = _pname .. " " .. _pver
          elseif _k == "CPACK_GENERATOR" then _v = "STGZ;TGZ;TZ"
          elseif _k == "CPACK_SOURCE_GENERATOR" then _v = "TBZ2;TGZ;TXZ;TZ"
          elseif _k == "CPACK_CMAKE_GENERATOR" then _v = "Unix Makefiles"
          elseif _k == "CPACK_INSTALL_PREFIX" then _v = get_var("CMAKE_INSTALL_PREFIX") or "/usr/local"
          elseif _k == "CPACK_PACKAGE_DESCRIPTION_SUMMARY" then _v = _pname .. " built using CMake"
          elseif _k == "CPACK_PACKAGE_VENDOR" then _v = ""
          else _v = ""
          end
        end
        return _v
      end
      local function _cpack_var(_k)
        local _v = _cpack_get(_k)
        _lines[#_lines+1] = "set(" .. _k .. " \"" .. tostring(_v or ""):gsub("[%z\n\r]", " ") .. "\")"
      end
      for _, _k in ipairs({"CPACK_PACKAGE_NAME", "CPACK_PACKAGE_VERSION", "CPACK_PACKAGE_VERSION_MAJOR", "CPACK_PACKAGE_VERSION_MINOR", "CPACK_PACKAGE_VERSION_PATCH", "CPACK_PACKAGE_DESCRIPTION_SUMMARY", "CPACK_PACKAGE_DESCRIPTION", "CPACK_PACKAGE_VENDOR", "CPACK_PACKAGE_CONTACT", "CPACK_PACKAGE_FILE_NAME", "CPACK_SOURCE_PACKAGE_FILE_NAME", "CPACK_GENERATOR", "CPACK_SOURCE_GENERATOR", "CPACK_DEBIAN_PACKAGE_DEPENDS", "CPACK_DEBIAN_PACKAGE_MAINTAINER", "CPACK_DEBIAN_PACKAGE_SHLIBDEPS", "CPACK_PACKAGE_INSTALL_DIRECTORY", "CPACK_SYSTEM_NAME", "CPACK_TOPLEVEL_TAG", "CPACK_CMAKE_GENERATOR", "CPACK_BUILD_CONFIG", "CPACK_MODULE_PATH"}) do _cpack_var(_k) end
      _lines[#_lines+1] = "set(CPACK_INSTALL_PREFIX \"" .. tostring(get_var("CMAKE_INSTALL_PREFIX") or "") .. "\")"
      _lines[#_lines+1] = "set(CPACK_BINARY_DIR \"" .. _bin .. "\")"
      local _src = get_var("CMAKE_SOURCE_DIR") or CFAKE_SRCDIR or ""
      _lines[#_lines+1] = "set(CPACK_BUILD_SOURCE_DIRS \"" .. _src .. ";" .. _bin .. "\")"
      _lines[#_lines+1] = "set(CPACK_INSTALL_CMAKE_PROJECTS \"" .. _bin .. ";" .. _pname .. ";ALL;/\")"
      local _fh = io.open(_bin .. "/CPackConfig.cmake", "w")
      if _fh then _fh:write(table.concat(_lines, "\n") .. "\n"); _fh:close() end
    end
    if result_var then set_var(result_var, name) end
    return
  end
  if base == "ctest" or base == "featuresummary" then
    if result_var then set_var(result_var, name) end
    return
  end
  local path = find_module_file(tostring(name))
  if not path and tostring(name):find("/Modules/") then
    local _base = basename(tostring(name))
    local _cand = CFAKE_SHARE .. "/modules/" .. _base
    if file_exists(_cand) then path = _cand end
  end
  if path and tostring(name):match("^Find") and not repl_find_basic() then
    local _pkg = tostring(name):sub(5)
    local _pre_up_found = get_var(_pkg:upper() .. "_FOUND")
    do_include_file(path)
    local _up = _pkg:upper()
    -- Only run the pkg-config/-l fallback for genuine package-finder modules
    -- (those that set <PKG>_FOUND themselves or call FPHSA). Helper modules
    -- named Find* (LLVM FindPrefixFromConfig) must not trigger probes.
    local _txt = read_all(path) or ""
    local _is_finder = _txt:find("_FOUND", 1, true) ~= nil or _txt:find("find_package_handle_standard_args", 1, true) ~= nil or _txt:find("FPHSA", 1, true) ~= nil
    if _is_finder and _pre_up_found == nil and not truthy(get_var(_up .. "_FOUND")) and not truthy(get_var(_pkg .. "_FOUND")) and repl_find_fallback_fwd and not tostring(name):lower():find("packagehandlestandardargs", 1, true) then repl_find_fallback_fwd(_pkg, _up, nil) end
    if result_var then set_var(result_var, path) end
    return
  end
  if not path then
    if optional then if result_var then set_var(result_var, tostring(name) .. "-NOTFOUND") end; return end
    -- try as literal file path
    if file_exists(tostring(name)) then path = tostring(name)
    else fatal("include: module not found: " .. tostring(name) .. " (searched CMAKE_MODULE_PATH and " .. CFAKE_SHARE .. "/modules)") end
  end
  if result_var then set_var(result_var, path) end
  do_include_file(path)
end)

local function enter_subdir(src_sub, bin_rel, exclude_all)
  local parent = cur_dir()
  local src_dir = src_sub
  if src_dir:sub(1,1) ~= "/" then src_dir = parent.src .. "/" .. src_dir end
  -- Absolute binary dir argument wins as-is (upstream semantics).
  -- Relative binary dir is relative to the current binary dir.
  local bin_dir
  if bin_rel then
    if bin_rel:sub(1,1) == "/" then bin_dir = bin_rel else bin_dir = parent.bin .. "/" .. bin_rel end
  else
    local rel_src = src_sub:gsub("^%.%/", "")
    if rel_src:sub(1,1) == "/" then
      -- Real CMake mirrors an absolute source directory relative to the
      -- nearest source-tree root instead of concatenating the absolute
      -- path onto the binary dir (mysql adds libedit by absolute path).
      local function _norm_tmp(p)
        local parts = {}
        for comp in tostring(p):gmatch("[^/]+") do
          if comp == ".." then if #parts > 0 then parts[#parts] = nil end
          elseif comp ~= "." then parts[#parts+1] = comp end
        end
        return "/" .. table.concat(parts, "/")
      end
      local src_norm = _norm_tmp(src_dir)
      local rel_mirror = nil
      local candidates = {}
      if CFAKE_SRCDIR and CFAKE_SRCDIR ~= "" then candidates[#candidates+1] = CFAKE_SRCDIR end
      if parent and parent.src and parent.src ~= "" then candidates[#candidates+1] = parent.src end
      for _, cand in ipairs(candidates) do
        local cn = _norm_tmp(cand)
        if src_norm == cn then rel_mirror = "."; break end
        if src_norm:sub(1, #cn + 1) == cn .. "/" then rel_mirror = src_norm:sub(#cn + 2); break end
      end
      if rel_mirror == nil or rel_mirror == "." then rel_mirror = basename(src_norm) end
      bin_dir = parent.bin .. "/" .. rel_mirror
    else
      bin_dir = parent.bin .. "/" .. rel_src
    end
  end
  -- normalize bin_dir: collapse ../ etc crudely via realpath-ish: use shell? do simple normalization
  local function norm(p)
    local parts = {}; for comp in p:gmatch("[^/]+") do
      if comp == ".." then table.remove(parts) elseif comp ~= "." then parts[#parts+1] = comp end
    end
    return "/" .. table.concat(parts, "/")
  end
  bin_dir = norm(bin_dir); src_dir = norm(src_dir)
  -- Re-entering the same (src,bin) pair is a script bug that oracle
  -- also loops on, but cfake must fail cleanly instead of recursing
  -- until C stack overflow (mono btls: BTLS_ROOT env-unset made
  -- add_subdirectory("" boringssl) resolve to the btls dir itself
  -- with bin nesting boringssl/boringssl/...). Detect the exact
  -- self-recursion: same src+bin already on the dir stack.
  for _, _d in ipairs(dir_stack) do
    if _d.src == src_dir then
      error("add_subdirectory: recursive entry of source dir " .. src_dir .. " (bin " .. bin_dir .. ")", 0)
    end
  end
  mkdir_p2(bin_dir)
  subdirs[#subdirs+1] = bin_dir
  -- new scope: chained child (cmake directory scope inheritance)
  scopes[#scopes+1] = _scope_new(false)
  local _child = {src = src_dir, bin = bin_dir, defines = {}, includes = {}, link_libs = {}, dir_props = {},
    vars = {}, cfg_flags = {}, exclude_from_all = ((parent and parent.exclude_from_all) or exclude_all) and true or nil}
  if parent and parent.src and parent.src ~= "" and src_dir ~= parent.src then
    S._dir_parents = S._dir_parents or {}
    local _pm = S._dir_parents[src_dir]
    if not _pm then _pm = {}; S._dir_parents[src_dir] = _pm end
    _pm[parent.src] = true
  end
  if parent and parent.dir_props then for _k, _v in pairs(parent.dir_props) do _child.dir_props[_k] = _v end end
  if parent then
    for _, _k in ipairs({"defines", "includes", "link_libs", "compile_opts", "link_opts", "linkdirs"}) do
      if parent[_k] then local _cp = {}; for _, _v in ipairs(parent[_k]) do _cp[#_cp+1] = _v end; _child[_k] = _cp end
    end
  end
  dir_stack[#dir_stack+1] = _child
  local listfile = src_dir .. "/CMakeLists.txt"
  if not file_exists(listfile) then error("add_subdirectory: no CMakeLists.txt in " .. src_dir) end
  local nodes = parse_file(listfile)
  -- set per-dir vars
  _scope_set(cur_scope(), "CMAKE_CURRENT_SOURCE_DIR", src_dir)
  _scope_set(cur_scope(), "CMAKE_CURRENT_BINARY_DIR", bin_dir)
  _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_DIR", src_dir)
  _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_FILE", listfile)
  _scope_set(cur_scope(), "CMAKE_SOURCE_DIR", CFAKE_SRCDIR)
  _scope_set(cur_scope(), "CMAKE_BINARY_DIR", CFAKE_BUILDDIR)
  local ok, res = _ts_exec_file(nodes, listfile)
  if ok then
    local _dok2, _dres2 = pcall(run_deferred_calls_for_dir, _child)
    if not _dok2 then ok = false; res = _dres2 end
  end
  -- Capture directory-scoped per-config compile flags before the scope
  -- is popped, so emit can reproduce directory-level overrides.
  do
    local _cf = {}
    for _, _lang in ipairs({"C", "CXX", "ASM", "ASM_NASM"}) do
      local _lf = get_var("CMAKE_" .. _lang .. "_FLAGS")
      if _lf ~= nil then _cf["CMAKE_" .. _lang .. "_FLAGS"] = _lf end
      for _, _cfg in ipairs({"DEBUG", "RELEASE", "RELWITHDEBINFO", "MINSIZEREL"}) do
        local _k = "CMAKE_" .. _lang .. "_FLAGS_" .. _cfg
        local _v = get_var(_k)
        if _v ~= nil then _cf[_k] = _v end
      end
    end
    for _, _lk in ipairs({"EXE", "SHARED", "MODULE", "STATIC"}) do
      local _k = "CMAKE_" .. _lk .. "_LINKER_FLAGS"
      local _lv = get_var(_k)
      if _lv ~= nil then _cf[_k] = _lv end
      for _, _cfg in ipairs({"DEBUG", "RELEASE", "RELWITHDEBINFO", "MINSIZEREL"}) do
        local _k2 = _k .. "_" .. _cfg
        local _v2 = get_var(_k2)
        if _v2 ~= nil then _cf[_k2] = _v2 end
      end
    end
    for _k, _v in pairs(_cf) do _child.cfg_flags[_k] = _v end
    local _dv = {}
    for _, _vn in ipairs({"CMAKE_POSITION_INDEPENDENT_CODE", "CMAKE_INCLUDE_CURRENT_DIR", "CMAKE_C_STANDARD", "CMAKE_C_EXTENSIONS", "CMAKE_CXX_STANDARD", "CMAKE_CXX_EXTENSIONS", "CMAKE_CXX_VISIBILITY_PRESET", "CMAKE_C_VISIBILITY_PRESET", "CMAKE_VISIBILITY_INLINES_HIDDEN", "CMAKE_AUTOMOC", "CMAKE_AUTOUIC", "CMAKE_ASM_COMPILE_OBJECT", "CMAKE_ASM_COMPILER_ARG1", "CMAKE_ASM_NASM_COMPILE_OBJECT", "CMAKE_ASM_NASM_COMPILER_ARG1", "CMAKE_ASM_MASM_COMPILE_OBJECT", "CMAKE_ASM_MASM_COMPILER_ARG1", "CMAKE_ASM_NASM_COMPILER", "CMAKE_ASM_COMPILER"}) do
      local _vv = get_var(_vn)
      if _vv ~= nil then _dv[_vn] = _vv end
    end
    for _k, _v in pairs(_dv) do _child.vars[_k] = _v end
  end
  -- pop dir
  table.remove(dir_stack)
  table.remove(scopes)
  if not ok then
    if tostring(res):find("__RETURN__", 1, true) then return end
    error(res)
  end
end
reg("subdirs", function(args)
  -- legacy alias for add_subdirectory (one or more dirs)
  for _, a in ipairs(args) do enter_subdir(tostring(a), nil) end
end)
reg("add_subdirectory", function(args)
  local src = args[1]; local bin = nil; local exclude_all = false
  for i = 2, #args do
    local a = tostring(args[i])
    if a == "EXCLUDE_FROM_ALL" then exclude_all = true
    elseif a ~= "SYSTEM" and bin == nil then bin = a end
  end
  enter_subdir(src, bin, exclude_all)
end)


-- Component targets for basic mode. find_package(XCB COMPONENTS CURSOR)
-- must give XCB::CURSOR. Qt asks per component, so resolve each
-- component by pkg-config name or link probe on derived lib names.
S._resolve_components = function(pkg, up, components)
  for _, comp in ipairs(components or {}) do
    local cu = comp:upper()
    local cl = comp:lower()
    local tname = pkg .. "::" .. comp
    local tname_up = up .. "::" .. comp
    local found = false
    local linkflag, incdir = "", ""
    local pccands = {pkg:lower() .. "-" .. cl, pkg:lower() .. cl, cl, pkg .. "-" .. cl}
    local pc2, pcm2 = pkg_try_all(pccands)
    if not pc2 then pc2, pcm2 = S._pc_resolve(pkg:lower() .. "-" .. cl) end
    if pc2 then
      local incs, links, defs = {}, {}, {}
      for tok in pc2:gmatch("%S+") do
        if tok:sub(1,2) == "-I" then incs[#incs+1] = tok:sub(3)
        elseif tok:sub(1,2) == "-D" then defs[#defs+1] = tok
        elseif tok:sub(1,2) == "-L" or tok:sub(1,2) == "-l" or tok == "-pthread" then links[#links+1] = tok
        else links[#links+1] = tok end
      end
      linkflag = join_list(links); incdir = incs[1] or ""
      found = true
    else
      local libcands = {pkg:lower() .. "-" .. cl, pkg:lower() .. cl, cl}
      for _, cand in ipairs(libcands) do
        local ok2 = false
        if _async_enabled() then local _o, _rc = repl.job_wait(repl.probe_link_async(false, "int main(void){return 0;}\n", "-l" .. cand)); ok2 = (_rc == 0)
        else ok2 = repl.probe_link(false, "int main(void){return 0;}\n", "-l" .. cand) end
        if ok2 then linkflag = "-l" .. cand; found = true; break end
      end
    end
    if not found then linkflag = get_var(up .. "_" .. cu .. "_LIBRARY") or "" end
    if linkflag ~= "" or found then
      incdir = incdir ~= "" and incdir or (get_var(up .. "_" .. cu .. "_INCLUDE_DIR") or get_var(up .. "_INCLUDE_DIR") or "")
      set_var(up .. "_" .. comp .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_" .. comp .. "_FOUND", "TRUE")
      set_var(up .. "_" .. cu .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_" .. cu .. "_FOUND", "TRUE")
      if linkflag ~= "" then set_var(up .. "_" .. cu .. "_LIBRARY", linkflag) end
      if incdir ~= "" then set_var(up .. "_" .. cu .. "_INCLUDE_DIR", incdir) end
      for _, tn in ipairs({tname, tname_up}) do
        if not targets[tn] and not alias_map[tn] then
          local tt = add_target(tn, "INTERFACE_LIBRARY", {})
          tt.imported = true
          if incdir ~= "" then tt.props.INTERFACE_INCLUDE_DIRECTORIES = incdir end
          if linkflag ~= "" then tt.props.INTERFACE_LINK_LIBRARIES = linkflag end
        end
      end
    else
      set_var(up .. "_" .. cu .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_" .. cu .. "_FOUND", "FALSE")
    end
  end
end

local function repl_find_fallback(pkg, up, version)
  if pkg == "Threads" then
    local _pthread_code = [[
#include <pthread.h>
static void* test_func(void* data) { return data; }
int main(void) {
  pthread_t thread;
  pthread_create(&thread, NULL, test_func, NULL);
  pthread_detach(thread);
  pthread_cancel(thread);
  pthread_join(thread, NULL);
  pthread_atfork(NULL, NULL, NULL);
  pthread_exit(NULL);
  return 0;
}
]]
    local _libc_ok
    if _async_enabled() then local _o, _rc = repl.job_wait(repl.probe_link_async(false, _pthread_code, "")); _libc_ok = (_rc == 0)
    else _libc_ok = repl.probe_link(false, _pthread_code, "") end
    set_var("CMAKE_USE_PTHREADS_INIT", "TRUE")
    set_var("CMAKE_USE_PTHREADS", "TRUE")
    set_var("Threads_FOUND", "TRUE"); _scope_set(cur_scope(), "Threads_FOUND", "TRUE")
    set_var("THREADS_FOUND", "TRUE"); _scope_set(cur_scope(), "THREADS_FOUND", "TRUE")
    if _libc_ok then
      set_var("CMAKE_HAVE_LIBC_PTHREAD", "TRUE")
      set_var("CMAKE_THREAD_LIBS_INIT", "")
      if not targets["Threads::Threads"] and not alias_map["Threads::Threads"] then
        local _tt = add_target("Threads::Threads", "INTERFACE_LIBRARY", {})
        _tt.imported = true
      end
    else
      set_var("CMAKE_THREAD_LIBS_INIT", "-pthread")
      set_var("CMAKE_HAVE_THREADS_LIBRARY", "TRUE")
      set_var("CMAKE_HAVE_LIBC_PTHREAD", "FALSE")
      set_var("THREADS_PREFER_PTHREAD_FLAG", "TRUE")
      if not targets["Threads::Threads"] and not alias_map["Threads::Threads"] then
        local _tt = add_target("Threads::Threads", "INTERFACE_LIBRARY", {})
        _tt.imported = true
        _tt.props.INTERFACE_LINK_LIBRARIES = "-pthread"
        _tt.props.INTERFACE_COMPILE_OPTIONS = "-pthread"
      end
    end
    return true
  end
  -- Order (blog5): 1) $PKG_CONFIG (C probe already honours $PKG_CONFIG env,
  --    else triplet-pkg-config, else pkg-config)  2) direct -l<name> link probe
  --    with the compiler as configured (-L/-I come from LDFLAGS/CPPFLAGS env).
  -- Nothing about where the library lives is hardcoded.
  local _pnames = {pkg}
  if version then _pnames[#_pnames+1] = pkg end
  _pnames[#_pnames+1] = pkg:lower()
  _pnames[#_pnames+1] = pkg:lower():gsub("_", "-")
  local pc, pcmod = pkg_try_all(_pnames)
  if (not pc) and version then pc = pkg_try_version(pkg, ">=", version); if pc then pcmod = pkg end end
  if not pc then pc, pcmod = S._pc_resolve(pkg) end
  if (not pc) and version and pcmod then pc = pkg_try_version(pcmod, ">=", version) end
  if pc then
    local _pver = S._pkg_version(pcmod or pkg)
    if _pver and _pver ~= "" then
      set_var(up .. "_VERSION", _pver); _scope_set(cur_scope(), up .. "_VERSION", _pver)
      set_var(pkg .. "_VERSION", _pver); _scope_set(cur_scope(), pkg .. "_VERSION", _pver)
      if version and version ~= "" and version_cmp(_pver, version) < 0 then
        return false
      end
    end
    local incs, libs, defs, incflags, linkflags = {}, {}, {}, {}, {}
    for tok in pc:gmatch("%S+") do
      if tok:sub(1,2) == "-I" then incs[#incs+1] = tok:sub(3); incflags[#incflags+1] = tok
      elseif tok:sub(1,2) == "-D" then defs[#defs+1] = tok
      elseif tok:sub(1,2) == "-L" or tok:sub(1,2) == "-l" or tok == "-pthread" then libs[#libs+1] = tok; linkflags[#linkflags+1] = tok
      else libs[#libs+1] = tok; linkflags[#linkflags+1] = tok end
    end
    set_var(up .. "_INCLUDE_DIRS", join_list(incs))
    set_var(up .. "_INCLUDE_DIR", incs[1] or "")
    set_var(up .. "_LIBRARIES", join_list(libs))
    local _firstlib = ""
    for _, _lt in ipairs(libs) do if _lt:sub(1,2) == "-l" then _firstlib = _lt; break end end
    if _firstlib == "" and #libs > 0 then _firstlib = libs[1] end
    set_var(up .. "_LIBRARY", _firstlib)
    set_var(up .. "_CFLAGS", join_list(incflags))
    set_var(up .. "_LDFLAGS", join_list(linkflags))
    set_var(up .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_FOUND", "TRUE")
    set_var(pkg .. "_FOUND", "TRUE"); _scope_set(cur_scope(), pkg .. "_FOUND", "TRUE")
    -- imported-style target for target_link_libraries(<pkg>) consumers
    local tname = pkg
    if not targets[tname] and not alias_map[tname] then
      local tt = add_target(tname, "UNKNOWN", {})
      tt.imported = true
      tt.props.INTERFACE_INCLUDE_DIRECTORIES = join_list(incs)
      if #defs > 0 then tt.props.INTERFACE_COMPILE_OPTIONS = join_list(defs) end
      tt.props.INTERFACE_LINK_LIBRARIES = join_list(linkflags)
      tt.props.CFAKE_PKGCONFIG_MODULE = pcmod
      tt.includes_pub = {}
      for _, _x in ipairs(incs) do tt.includes_pub[#tt.includes_pub+1] = tostring(_x) end
      tt.opts_pub = {}
      for _, _x in ipairs(defs) do tt.opts_pub[#tt.opts_pub+1] = tostring(_x) end
      tt.link_libs = {}; tt.link_libs_pub = {}
      for _, _x in ipairs(linkflags) do tt.link_libs[#tt.link_libs+1] = tostring(_x); tt.link_libs_pub[#tt.link_libs_pub+1] = tostring(_x) end
    end
    alias_map[pkg .. "::" .. pkg] = alias_map[pkg .. "::" .. pkg] or tname
    alias_map[up .. "::" .. pkg] = alias_map[up .. "::" .. pkg] or tname
    alias_map[pkg .. "::lib" .. pkg:lower()] = alias_map[pkg .. "::lib" .. pkg:lower()] or tname
    alias_map[pkg .. "::" .. pkg:lower()] = alias_map[pkg .. "::" .. pkg:lower()] or tname
    return true
  end
  local _cands, _seen = {}, {}
  for _, cand in ipairs({pkg:lower(), pkg, up, pkg:lower():gsub("_", "-")}) do if not _seen[cand] then _seen[cand] = true; _cands[#_cands+1] = cand end end
  local _cand_jobs = nil
  if _async_enabled() then
    _cand_jobs = {}
    for _, cand in ipairs(_cands) do _cand_jobs[cand] = repl.probe_link_async(false, "int main(void){return 0;}\n", "-l" .. cand) end
  end
  for _, cand in ipairs(_cands) do
    local _hit
    if _cand_jobs then local _o, _rc = repl.job_wait(_cand_jobs[cand]); _hit = (_rc == 0)
    else _hit = repl.probe_link(false, "int main(void){return 0;}\n", "-l" .. cand) end
    if _hit then
      set_var(up .. "_LIBRARIES", "-l" .. cand)
      set_var(up .. "_LIBRARY", "-l" .. cand)
      set_var(up .. "_INCLUDE_DIRS", "")
      set_var(up .. "_INCLUDE_DIR", "")
      set_var(up .. "_CFLAGS", "")
      set_var(up .. "_LDFLAGS", "-l" .. cand)
      set_var(up .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_FOUND", "TRUE")
      set_var(pkg .. "_FOUND", "TRUE"); _scope_set(cur_scope(), pkg .. "_FOUND", "TRUE")
      local tname = pkg
      if not targets[tname] and not alias_map[tname] then
        local tt = add_target(tname, "UNKNOWN", {})
        tt.imported = true
        tt.props.INTERFACE_LINK_LIBRARIES = "-l" .. cand
        tt.link_libs = { "-l" .. cand }; tt.link_libs_pub = { "-l" .. cand }
      end
      alias_map[pkg .. "::" .. pkg] = alias_map[pkg .. "::" .. pkg] or tname
      alias_map[up .. "::" .. pkg] = alias_map[up .. "::" .. pkg] or tname
      alias_map[pkg .. "::lib" .. pkg:lower()] = alias_map[pkg .. "::lib" .. pkg:lower()] or tname
      alias_map[pkg .. "::" .. pkg:lower()] = alias_map[pkg .. "::" .. pkg:lower()] or tname
      return true
    end
  end
  return false
end

-- Wrap package support for basic mode. Qt wraps system packages in
-- FindWrapSystem<Name>.cmake files (system) and FindWrap<Name>.cmake
-- files (system or bundled). find_package(WrapSystemZLIB) must give
-- WrapSystemZLIB::WrapSystemZLIB and ZLIB_FOUND. find_package(WrapZLIB)
-- must give WrapZLIB::WrapZLIB. In basic mode the FindWrap files never
-- load, so build the targets here from the fallback package data.
-- pkg is the full name, inner is the package without the Wrap prefix.
S._wrap_fallback = function(pkg, up, version, components)
  -- Generic Qt Wrap handling for basic mode. Qt ships
  -- FindWrapSystem<Name>.cmake (system) and FindWrap<Name>.cmake
  -- (system or bundled) modules. In basic mode Find modules never
  -- load, so resolve the inner package generically:
  --   WrapSystem<Name> / Wrap<Name> -> find_package(<Name>)
  --   WrapOpenSSL       -> OpenSSL::SSL (via WrapOpenSSLHeaders)
  --   WrapOpenSSLHeaders -> headers-only OpenSSL target
  -- Inner target names follow the upstream convention
  -- <Name>::<Name> with the guard checks below copying the
  -- FindWrap* modules: the wrap target links the inner target
  -- when it exists, otherwise carries the fallback vars.
  local function wrap_found(val)
    set_var(up .. "_FOUND", val); _scope_set(cur_scope(), up .. "_FOUND", val)
    set_var(pkg .. "_FOUND", val); _scope_set(cur_scope(), pkg .. "_FOUND", val)
  end
  local function wrap_target(name)
    if not targets[name] and not alias_map[name] then
      local tt = add_target(name, "INTERFACE_LIBRARY", {})
      tt.imported = true
      return tt
    end
    return targets[resolve_target(name)]
  end
  local inner = pkg:sub(5) -- strip "Wrap"
  local inner_up = inner:upper()
  local sys = inner:sub(1, 6) == "System"
  local base = inner
  if sys then base = inner:sub(7) end
  if base == "" then return false end
  local function copy_version(dst_up)
    local v = get_var(inner_up .. "_VERSION") or get_var(base:upper() .. "_VERSION")
      or get_var(inner_up .. "_VERSION_STRING") or get_var(base:upper() .. "_VERSION_STRING")
      or get_var(inner .. "_VERSION") or get_var(base .. "_VERSION")
    if v and v ~= "" then set_var(dst_up .. "_VERSION", v) end
    return v
  end
  -- OpenSSL family: WrapOpenSSLHeaders is headers-only (nolink),
  -- WrapOpenSSL links OpenSSL::SSL. Both need the inner
  -- OpenSSL::SSL / OpenSSL::Crypto targets built from fallback vars.
  if base == "OpenSSL" or base == "OpenSSLHeaders" then
    if not repl_find_fallback("OpenSSL", "OPENSSL", version) then
      if get_var("OPENSSL_INCLUDE_DIR") == nil and get_var("OPENSSL_FOUND") == nil then
        wrap_found("FALSE"); return false
      end
    end
    local inc = get_var("OPENSSL_INCLUDE_DIR") or get_var("OPENSSL_INCLUDE_DIRS") or ""
    local libs = get_var("OPENSSL_LIBRARIES") or ""
    local ssl = get_var("OPENSSL_SSL_LIBRARY") or ""
    local crypto = get_var("OPENSSL_CRYPTO_LIBRARY") or ""
    if ssl == "" and libs ~= "" then ssl = libs end
    if crypto == "" then crypto = ssl end
    if base == "OpenSSLHeaders" then
      if inc == "" then wrap_found("FALSE"); return false end
    end
    if not targets["OpenSSL::SSL"] and not alias_map["OpenSSL::SSL"] then
      local t1 = add_target("OpenSSL::SSL", "INTERFACE_LIBRARY", {}); t1.imported = true
      if inc ~= "" then t1.props.INTERFACE_INCLUDE_DIRECTORIES = inc end
      if ssl ~= "" then t1.props.INTERFACE_LINK_LIBRARIES = ssl end
    end
    if not targets["OpenSSL::Crypto"] and not alias_map["OpenSSL::Crypto"] then
      local t2 = add_target("OpenSSL::Crypto", "INTERFACE_LIBRARY", {}); t2.imported = true
      if inc ~= "" then t2.props.INTERFACE_INCLUDE_DIRECTORIES = inc end
      if crypto ~= "" then t2.props.INTERFACE_LINK_LIBRARIES = crypto end
    end
    local wt = wrap_target(pkg .. "::" .. pkg)
    if base == "OpenSSLHeaders" then
      if inc ~= "" then wt.props.INTERFACE_INCLUDE_DIRECTORIES = inc end
      wt.props._qt_is_nolink_target = "TRUE"
    else
      wt.props.INTERFACE_LINK_LIBRARIES = "OpenSSL::SSL"
    end
    wrap_found("TRUE"); copy_version(up)
    return true
  end
  -- Plain wrap: resolve the inner package generically. Try the
  -- pkg-config spellings the fallback already handles (exact,
  -- lower-case, dash form, stem and alnum matches). No per-package
  -- name tables: double-conversion resolves through the alnum
  -- stem rule, DoublEConversion through lower-case, and so on.
  local inner_pkg = base
  local inner_up2 = base:upper()
  local ok = repl_find_fallback(inner_pkg, inner_up2, version)
  if not ok then
    local low = base:lower()
    if low ~= inner_pkg then ok = repl_find_fallback(low, inner_up2, version) end
  end
  if not ok then
    local nodash = base:gsub("-", "")
    if nodash ~= base then ok = repl_find_fallback(nodash, inner_up2, version) end
  end
  if not ok then
    if not truthy(get_var(inner_up2 .. "_FOUND")) and not truthy(get_var(base .. "_FOUND")) then
      wrap_found("FALSE"); return false
    end
  end
  local libs = get_var(inner_up2 .. "_LIBRARIES") or get_var(base:upper() .. "_LIBRARIES") or ""
  local incs = get_var(inner_up2 .. "_INCLUDE_DIRS") or get_var(base:upper() .. "_INCLUDE_DIRS") or ""
  local inc1 = get_var(inner_up2 .. "_INCLUDE_DIR") or ""
  if incs == "" and inc1 ~= "" then incs = inc1 end
  -- Inner target: upstream convention <Name>::<Name>. PCRE2 is the
  -- documented exception: its config target is PCRE2::16BIT
  -- (component 16BIT), which FindWrapSystemPCRE2 requires.
  local inner_tname = base .. "::" .. base
  if base == "PCRE2" then inner_tname = "PCRE2::16BIT" end
  if not targets[inner_tname] and not alias_map[inner_tname] then
    local it = add_target(inner_tname, "INTERFACE_LIBRARY", {})
    it.imported = true
    if incs ~= "" then it.props.INTERFACE_INCLUDE_DIRECTORIES = incs end
    if libs ~= "" then it.props.INTERFACE_LINK_LIBRARIES = libs end
  end
  local wt = wrap_target(pkg .. "::" .. pkg)
  wt.props.INTERFACE_LINK_LIBRARIES = inner_tname
  if sys then wt.props.INTERFACE_QT_3RD_PARTY_PACKAGE_TYPE = "system" end
  wrap_found("TRUE")
  copy_version(up)
  return true
end

repl_find_fallback_fwd = repl_find_fallback
reg("find_package", function(args)
  local pkg = tostring(args[1] or "")
  if os.getenv("CFAKE_TRACE_TARGETS") then io.stderr:write("TRACE find_package pkg=" .. pkg .. " nargs=" .. #args .. "\n") end
  local required = false; local quiet = false; local no_module = false; local search_paths = {}
  local version = nil; local components = {}; local _fp_seen_components = false
  local mode = nil
  local i = 2
  while i <= #args do
    local a = args[i]
    if a == "REQUIRED" then required = true; i = i + 1
    elseif a == "QUIET" or a == "NO_POLICY_SCOPE" then quiet = true; i = i + 1
    elseif a == "NO_MODULE" then no_module = true; quiet = true; i = i + 1
    elseif a == "COMPONENTS" then
      _fp_seen_components = true
      i = i + 1
      while i <= #args and not (args[i] == "REQUIRED" or args[i] == "QUIET" or args[i] == "COMPONENTS" or args[i] == "OPTIONAL_COMPONENTS" or args[i] == "MODULE" or args[i] == "CONFIG") do components[#components+1] = args[i]; i = i + 1 end
    elseif a == "OPTIONAL_COMPONENTS" then
      i = i + 1
      while i <= #args and not (args[i] == "REQUIRED" or args[i] == "QUIET" or args[i] == "COMPONENTS" or args[i] == "OPTIONAL_COMPONENTS" or args[i] == "MODULE" or args[i] == "CONFIG") do components[#components+1] = args[i]; i = i + 1 end
    elseif a:match("^[0-9]") then version = a; i = i + 1
    elseif a == "EXACT" then i = i + 1
    elseif a == "MODULE" then
      -- MODULE keyword: force module mode. Clear the config-only
      -- flag so the Find module below runs even after an earlier
      -- plain find set no_module via a bare token path.
      no_module = false; i = i + 1
    elseif a == "CONFIG" then no_module = true; quiet = true; i = i + 1
    elseif a == "GLOBAL" or a == "REGISTRY_VIEW" or a == "NO_PACKAGE_ROOT_PATH" or a == "NO_CMAKE_PATH" or a == "NO_CMAKE_ENVIRONMENT_PATH" or a == "NO_SYSTEM_ENVIRONMENT_PATH" or a == "NO_CMAKE_SYSTEM_PATH" or a == "NO_CMAKE_BUILDS_PATH" or a == "CMAKE_FIND_ROOT_PATH_BOTH" or a == "ONLY_CMAKE_FIND_ROOT_PATH" or a == "NO_DEFAULT_PATH" then i = i + 1
    elseif a == "NAMES" or a == "PATHS" or a == "HINTS" or a == "PATH_SUFFIXES" or a == "REGISTRY_VIEW" then
      local _kw = a
      i = i + 1
      -- consume following values until keyword; PATHS/HINTS values become search prefixes
      while i <= #args and args[i] ~= "REQUIRED" and args[i] ~= "QUIET" and args[i] ~= "COMPONENTS" and args[i] ~= "OPTIONAL_COMPONENTS" and args[i] ~= "NAMES" and args[i] ~= "PATHS" and args[i] ~= "HINTS" do
        if _kw == "PATHS" or _kw == "HINTS" then search_paths[#search_paths+1] = args[i] end
        i = i + 1
      end
    elseif a == "PACKAGE_INIT" then i = i + 1
    else
      -- bare component (old-style signature without COMPONENTS keyword)
      components[#components+1] = a; i = i + 1
    end
  end
  local up = pkg:upper()
  -- Threads special (also available as our module)
  local found_mod = nil
  local _basic = repl_find_basic()
  -- Fast package search in basic mode: check pkg-config and compiler
  -- link probes for a library derived from the package name before
  -- evaluating package-specific Find/Config files. Package files may
  -- poke at host paths (/include etc.) and leak cross-compile-unclean
  -- include dirs; probing with the configured compiler honours its
  -- sysroot/include/lib paths.
  if _basic and pkg == "PkgConfig" then
    local _pcexe = S._pkg_effective_exe()
    if _pcexe ~= "" then
      local _pcver = ""
      local _h = io.popen(shell_quote_early(_pcexe) .. " --version 2>/dev/null")
      if _h then _pcver = (_h:read("*l") or ""):gsub("%s+$", ""); _h:close() end
      set_var("PKG_CONFIG_FOUND", "TRUE"); _scope_set(cur_scope(), "PKG_CONFIG_FOUND", "TRUE")
      set_var("PkgConfig_FOUND", "TRUE"); _scope_set(cur_scope(), "PkgConfig_FOUND", "TRUE")
      set_var("PKG_CONFIG_EXECUTABLE", _pcexe); _scope_set(cur_scope(), "PKG_CONFIG_EXECUTABLE", _pcexe)
      if _pcver ~= "" then
        set_var("PKG_CONFIG_VERSION", _pcver); _scope_set(cur_scope(), "PKG_CONFIG_VERSION", _pcver)
        set_var("PKG_CONFIG_VERSION_STRING", _pcver); _scope_set(cur_scope(), "PKG_CONFIG_VERSION_STRING", _pcver)
      end
    else
      set_var("PKG_CONFIG_FOUND", "FALSE"); _scope_set(cur_scope(), "PKG_CONFIG_FOUND", "FALSE")
      set_var("PkgConfig_FOUND", "FALSE"); _scope_set(cur_scope(), "PkgConfig_FOUND", "FALSE")
    end
    return
  end
  if _basic and (pkg == "Python3" or pkg == "Python" or pkg == "PythonInterp" or pkg == "Python3Interp") then
    local _py = get_var(up .. "_EXECUTABLE") or get_var("Python3_EXECUTABLE") or get_var("Python_EXECUTABLE") or ""
    if _py == "" or _py:match("%-NOTFOUND$") then
      local _h = io.popen("command -v python3 2>/dev/null")
      if _h then _py = (_h:read("*l") or ""):gsub("%s+$", ""); _h:close() end
    end
    if _py ~= "" then
      local _pyv = ""
      local _hv = io.popen(shell_quote_early(_py) .. " -c 'import sys; print(\"%d.%d.%d\" % sys.version_info[:3])' 2>/dev/null")
      if _hv then _pyv = (_hv:read("*l") or ""):gsub("%s+$", ""); _hv:close() end
      for _, _pfx in ipairs({pkg, up}) do
        set_var(_pfx .. "_EXECUTABLE", _py); _scope_set(cur_scope(), _pfx .. "_EXECUTABLE", _py)
        set_var(_pfx .. "_FOUND", "TRUE"); _scope_set(cur_scope(), _pfx .. "_FOUND", "TRUE")
        set_var(_pfx .. "_Interpreter_FOUND", "TRUE"); _scope_set(cur_scope(), _pfx .. "_Interpreter_FOUND", "TRUE")
        if _pyv ~= "" then
          set_var(_pfx .. "_VERSION", _pyv); _scope_set(cur_scope(), _pfx .. "_VERSION", _pyv)
          local _vmaj, _vmin, _vpat = _pyv:match("^(%d+)%.(%d+)%.?(%d*)$")
          if _vmaj then
            set_var(_pfx .. "_VERSION_MAJOR", _vmaj); set_var(_pfx .. "_VERSION_MINOR", _vmin); set_var(_pfx .. "_VERSION_PATCH", _vpat)
          end
        end
      end
      set_var("PYTHON_EXECUTABLE", _py); _scope_set(cur_scope(), "PYTHON_EXECUTABLE", _py)
      local _pt = "Python::Interpreter"
      if pkg == "Python3" or pkg == "Python3Interp" then _pt = "Python3::Interpreter" end
      if not targets[resolve_target(_pt)] and not alias_map[_pt] then
        local _it = add_target(_pt, "EXECUTABLE", {})
        _it.imported = true
        _it.props.IMPORTED_LOCATION = _py
      end
      if pkg == "Python3" or pkg == "Python3Interp" then
        alias_map["Python3::Interpreter"] = alias_map["Python3::Interpreter"] or _pt
      end
      return
    else
      set_var(up .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", "FALSE")
      set_var(pkg .. "_FOUND", "FALSE"); _scope_set(cur_scope(), pkg .. "_FOUND", "FALSE")
      if required then fatal("find_package(" .. pkg .. ") REQUIRED but python3 not in PATH") end
      return
    end
  end
  if pkg == "PkgConfig" and _basic then
    return
  end
  if _basic and pkg:sub(1, 4) ~= "Wrap" and repl_find_fallback(pkg, up, version) then
    if #components > 0 then S._resolve_components(pkg, up, components) end
    return
  end
  if not no_module then
    found_mod = find_module_file("Find" .. pkg)
    if not found_mod then found_mod = find_module_file(pkg) end
  end
  if found_mod then
    -- set standard vars before include so module can use version/components
    _scope_set(cur_scope(), up .. "_FIND_VERSION", version or "")
    _scope_set(cur_scope(), up .. "_FIND_COMPONENTS", join_list(components))
    _scope_set(cur_scope(), pkg .. "_FIND_VERSION", version or "")
    _scope_set(cur_scope(), pkg .. "_FIND_COMPONENTS", join_list(components))
    _scope_set(cur_scope(), up .. "_FIND_OPTIONAL_COMPONENTS", join_list(components))
    _scope_set(cur_scope(), pkg .. "_FIND_OPTIONAL_COMPONENTS", join_list(components))
    local ok, res = pcall(do_include_file, found_mod)
    if not ok then
      if tostring(res):find("__RETURN__", 1, true) then ok = true else error(res) end
    end
    -- determine found
    local fvar = up .. "_FOUND"
    local fv = get_var(fvar) or get_var(pkg .. "_FOUND")
    if fv ~= nil and not truthy(fv) and get_var(pkg .. "_FOUND") ~= nil then fv = get_var(pkg .. "_FOUND") end
    if not truthy(fv) then
      -- module ran but found nothing: blog5 fallback still applies, unless the
      -- module explicitly rejected (version too old etc.) via <PKG>_CFAKE_NO_FALLBACK.
      if truthy(get_var(up .. "_CFAKE_NO_FALLBACK")) then
        -- authoritative not-found: keep FALSE
      elseif repl_find_fallback(pkg, up, version) then fv = get_var(fvar) end
    end
    if fv == nil then
      -- guess from <pkg>_INCLUDE_DIRS/<pkg>_LIBRARIES presence
      if get_var(up .. "_INCLUDE_DIR") or get_var(up .. "_INCLUDE_DIRS") or get_var(up .. "_LIBRARY") or get_var(up .. "_LIBRARIES") then _scope_set(cur_scope(), fvar, "TRUE"); fv = "TRUE" end
    end
    if required and not truthy(fv) then fatal("find_package(" .. pkg .. ") REQUIRED but not found (module " .. found_mod .. " did not set " .. fvar .. ")") end
    -- propagate components found flags
    for _, c in ipairs(components) do
      local cf = get_var(up .. "_" .. c:upper() .. "_FOUND")
      if cf == nil then _scope_set(cur_scope(), up .. "_" .. c:upper() .. "_FOUND", fv or "FALSE") end
    end
    set_var(pkg .. "_FOUND", fv or "FALSE"); _scope_set(cur_scope(), pkg .. "_FOUND", fv or "FALSE")
    set_var(up .. "_FOUND", fv or "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", fv or "FALSE")
    if truthy(fv) then
      for _, _cc in ipairs(components) do
        local _ct = pkg .. "::" .. _cc
        if not targets[resolve_target(_ct)] and not alias_map[_ct] then
          local _cu = _cc:upper()
          local _clib = get_var(up .. "_" .. _cu .. "_LIBRARY")
          local _cinc = get_var(up .. "_" .. _cu .. "_INCLUDE_DIR") or get_var(up .. "_" .. _cu .. "_INCLUDE_DIRS")
          if (_clib and _clib ~= "") or (_cinc and _cinc ~= "") then
            if true then
              local _nt = add_target(_ct, "UNKNOWN", {}, nil)
              _nt.imported = true
              if _clib and _clib ~= "" then
                if _clib:sub(1, 1) == "/" then _nt.props.IMPORTED_LOCATION = _clib
                else _nt.props.INTERFACE_LINK_LIBRARIES = _clib end
              end
              if _cinc and _cinc ~= "" then _nt.props.INTERFACE_INCLUDE_DIRECTORIES = _cinc end
            end
          end
        end
      end
    end
    return
  end
  if _basic and pkg:sub(1, 4) == "Wrap" and pkg ~= "Wrap" then
    if S._wrap_fallback(pkg, up, version, components) then
      if required and not truthy(get_var(up .. "_FOUND")) then fatal("find_package(" .. pkg .. ") REQUIRED but not found (basic wrap)") end
      return
    end
    if required then fatal("find_package(" .. pkg .. ") REQUIRED but not found (basic wrap, no inner package)") end
    set_var(up .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", "FALSE")
    set_var(pkg .. "_FOUND", "FALSE"); _scope_set(cur_scope(), pkg .. "_FOUND", "FALSE")
    return
  end
  -- config mode: look for <pkg>Config.cmake under prefix/lib/cmake/<pkg>, build dirs, CMAKE_PREFIX_PATH
  local search_dirs = {}
  local prefix = get_var("CMAKE_INSTALL_PREFIX") or "/usr/local"
  for _, d in ipairs(list_of(get_var("CMAKE_PREFIX_PATH"))) do
    search_dirs[#search_dirs+1] = d .. "/lib/cmake/" .. pkg
    search_dirs[#search_dirs+1] = d .. "/share/cmake/" .. pkg
    search_dirs[#search_dirs+1] = d .. "/CMake"
    search_dirs[#search_dirs+1] = d .. "/share/" .. pkg .. "/cmake"
    search_dirs[#search_dirs+1] = d .. "/cmake/" .. pkg
    search_dirs[#search_dirs+1] = d .. "/" .. pkg
    search_dirs[#search_dirs+1] = d
  end
  if prefix ~= "" then
    search_dirs[#search_dirs+1] = prefix .. "/lib/cmake/" .. pkg
    search_dirs[#search_dirs+1] = prefix .. "/share/cmake/" .. pkg
    search_dirs[#search_dirs+1] = prefix .. "/share/" .. pkg .. "/cmake"
    search_dirs[#search_dirs+1] = prefix .. "/CMake"
  end
  -- Default system prefixes (CMakeFindPackageOrder semantics):
  -- /usr/local, /usr and / in that order. Sabotage links every
  -- installed package payload into / (prefix /), so /lib/cmake and
  -- /share/cmake are the real locations. /usr/local first keeps
  -- oracle order for the common case. No filesystem scan: fixed
  -- candidate dirs only, probed with file_exists.
  if prefix ~= "/usr/local" then
    search_dirs[#search_dirs+1] = "/usr/local/lib/cmake/" .. pkg
    search_dirs[#search_dirs+1] = "/usr/local/share/cmake/" .. pkg
    search_dirs[#search_dirs+1] = "/usr/local/share/" .. pkg .. "/cmake"
  end
  search_dirs[#search_dirs+1] = "/usr/lib/cmake/" .. pkg
  search_dirs[#search_dirs+1] = "/usr/share/cmake/" .. pkg
  search_dirs[#search_dirs+1] = "/usr/share/" .. pkg .. "/cmake"
  search_dirs[#search_dirs+1] = "/lib/cmake/" .. pkg
  search_dirs[#search_dirs+1] = "/share/cmake/" .. pkg
  search_dirs[#search_dirs+1] = "/share/" .. pkg .. "/cmake"
  for _, d in ipairs(search_paths) do
    search_dirs[#search_dirs+1] = d
    search_dirs[#search_dirs+1] = d .. "/lib/cmake/" .. pkg
    search_dirs[#search_dirs+1] = d .. "/share/cmake/" .. pkg
  end
  search_dirs[#search_dirs+1] = CFAKE_SRCDIR .. "/" .. pkg
  local cfg = nil
  for _, d in ipairs(search_dirs) do
    for _, cand in ipairs({pkg .. "Config.cmake", pkg:lower() .. "-config.cmake", pkg:lower() .. "_config.cmake"}) do
      local p = d .. "/" .. cand
      if file_exists(p) then cfg = p; break end
    end
    if cfg then break end
  end
  if cfg then
    _scope_set(cur_scope(), "CMAKE_FIND_PACKAGE_NAME", pkg)
    _scope_set(cur_scope(), up .. "_FIND_VERSION", version or "")
    _scope_set(cur_scope(), up .. "_FIND_COMPONENTS", join_list(components))
    _scope_set(cur_scope(), pkg .. "_FIND_VERSION", version or "")
    _scope_set(cur_scope(), pkg .. "_FIND_COMPONENTS", join_list(components))
    _scope_set(cur_scope(), up .. "_FIND_OPTIONAL_COMPONENTS", _fp_seen_components and "" or join_list(components))
    _scope_set(cur_scope(), pkg .. "_FIND_OPTIONAL_COMPONENTS", _fp_seen_components and "" or join_list(components))
    _scope_set(cur_scope(), up .. "_FIND_QUIETLY", quiet and "TRUE" or "FALSE")
    _scope_set(cur_scope(), pkg .. "_FIND_QUIETLY", get_var(up .. "_FIND_QUIETLY"))
    _scope_set(cur_scope(), up .. "_FIND_REQUIRED", required and "TRUE" or "FALSE")
    _scope_set(cur_scope(), pkg .. "_FIND_REQUIRED", get_var(up .. "_FIND_REQUIRED"))
    for _, _c in ipairs(components) do
      _scope_set(cur_scope(), up .. "_FIND_REQUIRED_" .. _c, required and "TRUE" or "FALSE")
      _scope_set(cur_scope(), pkg .. "_FIND_REQUIRED_" .. _c, get_var(up .. "_FIND_REQUIRED_" .. _c))
    end
    -- oracle sets _IMPORT_PREFIX to the package prefix (four levels
    -- up from share/cmake/<pkg>/, three from lib/cmake/<pkg>/).
    -- Compute from the config path: strip /share/cmake/<pkg>/<file>
    -- or /lib/cmake/<pkg>/<file> suffixes.
    do
      local _imp = cfg
      _imp = _imp:gsub("/[^/]+/[^/]+/[^/]+/[^/]+$", "")
      if _imp == "" then _imp = "/" end
      _scope_set(cur_scope(), "_IMPORT_PREFIX", _imp)
      set_var("_IMPORT_PREFIX", _imp)
    end
    local _cfg_ok, _cfg_res = pcall(do_include_file, cfg)
    if not _cfg_ok then
      if tostring(_cfg_res):find("__RETURN__", 1, true) then _cfg_ok = true
      elseif required then error(_cfg_res)
      else
        -- A broken config file fails the include but must not abort
        -- a QUIET non-required find. Clear partial state and fall
        -- through to the pkg-config fallback below.
        _scope_set(cur_scope(), up .. "_FOUND", "FALSE"); set_var(up .. "_FOUND", "FALSE")
        set_var(pkg .. "_FOUND", "FALSE"); _scope_set(cur_scope(), pkg .. "_FOUND", "FALSE")
        if repl_find_fallback(pkg, up, version) then return end
        return
      end
    end
    _scope_set(cur_scope(), up .. "_FOUND", "TRUE"); set_var(up .. "_FOUND", "TRUE")
    set_var(pkg .. "_FOUND", "TRUE"); _scope_set(cur_scope(), pkg .. "_FOUND", "TRUE")
    return
  end
  if pkg == "Python" then
    -- find_package(Python) is the FindPython3 module in upstream
    -- (Python3 renamed). Treat it as an interpreter find so
    -- Python_Interpreter_FOUND and Python_EXECUTABLE are set.
    local _out, _rc = repl.execute({"sh", "-c", "command -v python3"})
    if _rc == 0 and _out and _out:match("%S") then
      local _path = tostring(_out):gsub("%s+$", "")
      set_var("Python_EXECUTABLE", _path); _scope_set(cur_scope(), "Python_EXECUTABLE", _path)
      set_var("Python_Interpreter_FOUND", "TRUE"); _scope_set(cur_scope(), "Python_Interpreter_FOUND", "TRUE")
      set_var("Python_FOUND", "TRUE"); _scope_set(cur_scope(), "Python_FOUND", "TRUE")
      set_var(up .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_FOUND", "TRUE")
      set_var(pkg .. "_FOUND", "TRUE"); _scope_set(cur_scope(), pkg .. "_FOUND", "TRUE")
      if not targets["Python::Interpreter"] and not alias_map["Python::Interpreter"] then
        local _it = add_target("Python::Interpreter", "EXECUTABLE", {})
        _it.imported = true
        _it.props.IMPORTED_LOCATION = _path
      end
      return
    end
    set_var("Python_FOUND", "FALSE"); _scope_set(cur_scope(), "Python_FOUND", "FALSE")
    set_var(up .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", "FALSE")
    if required then fatal("find_package(Python) REQUIRED but not found (no python3 in PATH)") end
    return
  end
  if pkg == "Git" or pkg == "Hg" or pkg == "PythonInterp" or pkg == "Python3Interp" or pkg == "Perl" then
    local _prog = pkg; if pkg == "Hg" then _prog = "hg" elseif pkg == "Git" then _prog = "git" elseif pkg:find("Python") then _prog = "python3" end
    local _out, _rc = repl.execute({"sh", "-c", "command -v " .. shell_quote_early(_prog)})
    if _rc == 0 and _out and _out:match("%S") then
      local _path = tostring(_out):gsub("%s+$", "")
      if pkg == "Git" then set_var("GIT_EXECUTABLE", _path); set_var("GIT_FOUND", "TRUE") end
      if pkg == "Hg" then set_var("HG_EXECUTABLE", _path); set_var("HG_FOUND", "TRUE") end
      set_var(up .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_FOUND", "TRUE")
      set_var(pkg .. "_FOUND", "TRUE"); _scope_set(cur_scope(), pkg .. "_FOUND", "TRUE")
      return
    end
  end
  if no_module then
    set_var(up .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", "FALSE")
    set_var(pkg .. "_FOUND", "FALSE"); _scope_set(cur_scope(), pkg .. "_FOUND", "FALSE")
    if required then fatal("find_package(" .. pkg .. ") REQUIRED but no config file was found") end
    return
  end
  if repl_find_fallback(pkg, up, version) then
    if _basic and #components > 0 then S._resolve_components(pkg, up, components) end
    return
  end
  -- (legacy inline fallback kept below for reference; unreachable)
  local pc_out = pkg_try(pkg)
  if pc_out then
    local incdirs, libs = {}, {}
    for tok in pc_out:gmatch("%S+") do
      if tok:sub(1,2) == "-I" then incdirs[#incdirs+1] = tok:sub(3)
      elseif tok:sub(1,2) == "-L" or tok:sub(1,2) == "-l" then libs[#libs+1] = tok
      else libs[#libs+1] = tok end
    end
    set_var(up .. "_INCLUDE_DIRS", join_list(incdirs))
    set_var(up .. "_INCLUDE_DIR", incdirs[1] or "")
    set_var(up .. "_LIBRARIES", join_list(libs))
    set_var(up .. "_FOUND", "TRUE"); _scope_set(cur_scope(), up .. "_FOUND", "TRUE")
    set_var(pkg .. "_FOUND", "TRUE")
    return
  end
  set_var(up .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", "FALSE")
  set_var(pkg .. "_FOUND", "FALSE")
  if required then fatal("find_package(" .. pkg .. ") REQUIRED but not found (no Find module, no config, pkg-config failed)") end
end)

S._hdr_dir_cache = S._hdr_dir_cache or {}
S._header_dir_for = function(header)
  local key = tostring(header)
  local cached = S._hdr_dir_cache[key]
  if cached ~= nil then return cached ~= false and cached or nil end
  local ccmd = (S.tc and (S.tc.CC or S.tc.CXX)) or ""
  if ccmd == "" then S._hdr_dir_cache[key] = false; return nil end
  local qcc = tostring(ccmd):gsub("'", "'\\''")
  local qh = tostring(header):gsub("'", "'\\''")
  local cmd = "printf '#include <" .. qh .. ">\n' | '" .. qcc .. "' -E -H -x c - 2>&1 >/dev/null"
  local out = repl.execute({"sh", "-c", cmd}) or ""
  local hp = tostring(out):match("^%.%s*([^%s]+)")
  local dir = nil
  if hp and hp:sub(1, 1) == "/" then
    local hnorm = tostring(header):gsub("^/+", "")
    local suffix = "/" .. hnorm
    if hnorm ~= "" and #hp > #suffix and hp:sub(-#suffix) == suffix then
      dir = hp:sub(1, #hp - #suffix)
    else
      dir = dirname(hp)
    end
  end
  if dir and dir ~= "" then
    S._hdr_dir_cache[key] = dir
    return dir
  end
  S._hdr_dir_cache[key] = false
  return nil
end

S._lib_abs_cache = S._lib_abs_cache or {}
S._resolve_lib_abs = function(name)
  local cached = S._lib_abs_cache[name]
  if cached ~= nil then return cached ~= false and cached or nil end
  local ccmd = (S.tc and (S.tc.CC or S.tc.CXX)) or ""
  if ccmd == "" then S._lib_abs_cache[name] = false; return nil end
  local base = split_words(ccmd)
  for _, ext in ipairs({".so", ".a"}) do
    local w = {}
    for _, x in ipairs(base) do w[#w+1] = x end
    w[#w+1] = "-print-file-name=lib" .. tostring(name) .. ext
    local out, rc = repl.execute(w)
    out = tostring(out or ""):gsub("%s+$", "")
    if rc == 0 and out ~= "" and out:sub(1,1) == "/" and file_exists(out) then
      S._lib_abs_cache[name] = out
      return out
    end
  end
  S._lib_abs_cache[name] = false
  return nil
end

local function find_kind(args, kind)
  -- find_library(VAR names... [PATHS ...] [NAMES_PER_DIR] [NO_DEFAULT_PATH] [REQUIRED]...)
  -- find_path(VAR names... [PATHS ...] ...)
  -- find_program(VAR names... [PATHS ...] ...)
  -- find_file(VAR names... ...)
  local var = args[1]
  local _find_set = function(vv, val)
    local _old = cache_vars[vv]
    cache_vars[vv] = val
    -- Oracle find_* stores the result in the cache entry and makes
    -- it the visible value in every scope holding a normal shadow
    -- of the old cache entry (and the current scope). Enclosing
    -- shadows that do NOT mirror the old cache value keep their
    -- normal value, matching plain CACHE writes.
    for _si = 1, #scopes - 1 do
      if _scope_has_own(scopes[_si], vv) then
        local _sh = scopes[_si][vv]
        if _sh == _old then _scope_set(scopes[_si], vv, val) end
      end
    end
    set_var(vv, val)
  end
  local _cached = get_var(var)
  if _cached ~= nil and tostring(_cached) ~= "" and tostring(_cached):find("NOTFOUND") == nil then
    -- CMP0125 NEW: find commands always return an absolute path and
    -- normalize an existing cached/normal value on subsequent calls.
    if not policy_old("CMP0125") then
      local _cv = tostring(_cached)
      if _cv:sub(1, 1) == "/" then
        local _nc = S._norm_abs(_cv)
        if _nc ~= _cv then _find_set(var, _nc); _scope_set(cur_scope(), var, _nc) end
      end
    end
    return
  end
  local names = {}; local paths = {}; local path_is_hint = {}; local suffixes = {}; local _no_default = false
  local i = 2; local mode = nil

  while i <= #args do
    local a = args[i]
    if a == "PATHS" or a == "HINTS" then mode = a; i = i + 1
    elseif a == "NAMES" then mode = "NAMES"; i = i + 1
    elseif a == "REQUIRED" then i = i + 1 -- ignore
    elseif a == "NO_DEFAULT_PATH" then _no_default = true; i = i + 1
    elseif a == "NO_PACKAGE_ROOT_PATH" or a == "NO_CMAKE_PATH" or a == "NO_CMAKE_ENVIRONMENT_PATH" or a == "NO_SYSTEM_ENVIRONMENT_PATH" or a == "NO_CMAKE_SYSTEM_PATH" or a == "CMAKE_FIND_ROOT_PATH_BOTH" or a == "ONLY_CMAKE_FIND_ROOT_PATH" or a == "NO_CMAKE_BUILDS_PATH" or a == "CMP0144" then i = i + 1
    elseif a == "PATH_SUFFIXES" then
      mode = "SUFFIXES"; i = i + 1
    elseif mode == nil and #names > 0 and tostring(a):sub(1,1) == "/" then
      -- positional paths after the first name (find_library(VAR name /dir...))
      paths[#paths+1] = a; path_is_hint[#paths] = false; i = i + 1
    else
      if mode == "PATHS" or mode == "HINTS" then paths[#paths+1] = a; path_is_hint[#paths] = (mode == "HINTS")
      elseif mode == "SUFFIXES" then suffixes[#suffixes+1] = a
      else names[#names+1] = a end
      i = i + 1
    end
  end
  local _prefix_bases = {}
  do
    local function _add_prefix_base(_p)
      local _s = tostring(_p)
      if _s == "" then return end
      _s = _s:gsub("/+$", "")
      if _s == "" then _s = "/" end
      _prefix_bases[#_prefix_bases+1] = _s
    end
    for _, _p in ipairs(list_of(get_var("CMAKE_PREFIX_PATH") or "")) do _add_prefix_base(_p) end
    for _, _p in ipairs(list_of(os.getenv("CMAKE_PREFIX_PATH") or "")) do _add_prefix_base(_p) end
  end
  local function _prefix_join(_base, _sub)
    if _base == "/" then return "/" .. _sub end
    return _base .. "/" .. _sub
  end
  if kind == "program" then
    for _, n in ipairs(names) do
      -- CMAKE_PREFIX_PATH is searched before PATH, with the bin/sbin
      -- suffixes typical for installed prefixes (zig-config: LLVM's
      -- llvm-config lives in the prefix given by -DCMAKE_PREFIX_PATH).
      for _, _pb in ipairs(_prefix_bases) do
        for _, _sub in ipairs({"bin", "sbin"}) do
          local _cand = _prefix_join(_pb, _sub) .. "/" .. tostring(n)
          if file_exists(_cand) then _find_set(var, _cand); _scope_set(cur_scope(), var, _cand); return end
        end
      end
      if not _no_default then
        local out, rc = repl.execute({"sh", "-c", "command -v '" .. tostring(n):gsub("'", "'\\''") .. "'"})
        out = (out or ""):gsub("%s+$", "")
        if rc == 0 and out ~= "" then _find_set(var, out); return end
      end
      -- PATH_SUFFIXES dirs under PATH entries and explicit PATHS:
      -- existence-checked fixed candidates (FindQt4 qmake in bin/).
      for _, _pd in ipairs(paths) do
        for _, _pdd in ipairs(list_of(tostring(_pd))) do
          for _, _suf in ipairs(suffixes) do
            local _cand = _pdd .. "/" .. tostring(_suf) .. "/" .. tostring(n)
            if file_exists(_cand) then _find_set(var, _cand); _scope_set(cur_scope(), var, _cand); return end
          end
          local _cand0 = _pdd .. "/" .. tostring(n)
          if file_exists(_cand0) then _find_set(var, _cand0); _scope_set(cur_scope(), var, _cand0); return end
        end
      end
      for _, _suf in ipairs(_no_default and {} or suffixes) do
        local _roots = {"/", "/usr", "/usr/local"}
        local _pathenv = os.getenv("PATH") or ""
        for _pe in _pathenv:gmatch("[^:]+") do
          if _pe ~= "" and _pe:sub(1,1) == "/" then
            _roots[#_roots+1] = _pe
            local _par = _pe:match("^(.*)/[^/]+$")
            if _par and _par ~= "" then _roots[#_roots+1] = _par end
          end
        end
        for _, _root in ipairs(_roots) do
          local _cand = _root .. "/" .. tostring(_suf) .. "/" .. tostring(n)
          if _root == "/" then _cand = "/" .. tostring(_suf) .. "/" .. tostring(n) end
          if file_exists(_cand) then _find_set(var, _cand); _scope_set(cur_scope(), var, _cand); return end
        end
      end
    end
    _find_set(var, var .. "-NOTFOUND"); _scope_set(cur_scope(), var, var .. "-NOTFOUND")
    return
  elseif kind == "library" then
    -- CMAKE_PREFIX_PATH prefixes are searched before HINTS/PATHS, matching
    -- CMake search order. A root prefix "/" must join as "/lib", not "//lib".
    for _, _pb in ipairs(_prefix_bases) do
      for _, _sub in ipairs({"lib", "lib64"}) do
        local _pdir = _prefix_join(_pb, _sub)
        for _, n in ipairs(names) do
          local _nm = tostring(n)
          if _nm:sub(1, 2) == "-l" then _nm = _nm:sub(3) end
          for _, cand in ipairs({"lib" .. _nm .. ".so", "lib" .. _nm .. ".a", _nm}) do
            local p = _pdir .. "/" .. cand
            if file_exists(p) then _find_set(var, p); _scope_set(cur_scope(), var, p); return end
          end
        end
        for _, _suf in ipairs(suffixes) do
          local _sdir = _pdir .. "/" .. tostring(_suf)
          for _, n in ipairs(names) do
            local _nm = tostring(n)
            if _nm:sub(1, 2) == "-l" then _nm = _nm:sub(3) end
            for _, cand in ipairs({"lib" .. _nm .. ".so", "lib" .. _nm .. ".a", _nm}) do
              local p = _sdir .. "/" .. cand
              if file_exists(p) then _find_set(var, p); _scope_set(cur_scope(), var, p); return end
            end
          end
        end
      end
    end
    -- Script-named HINTS/PATHS dirs first: a module that passes a
    -- lib dir expects a path back (FindQt4 derives QT_LIBRARY_DIR
    -- from it; a bare -l probe result breaks that derivation).
    -- PATH_SUFFIXES append below each hint dir. Existence-checked
    -- fixed candidates only, no scan.
    for _, d in ipairs(paths) do
      for _, _pd2 in ipairs(list_of(tostring(d))) do
        -- CMake searches each PATH_SUFFIXES directory below a hint
        -- before the hint directory itself, preserving the raw path
        -- spelling (//lib/../lib is distinct from /lib).
        for _, _suf in ipairs(suffixes) do
          for _, n in ipairs(names) do
            local _nm2 = tostring(n)
            if _nm2:sub(1, 2) == "-l" then _nm2 = _nm2:sub(3) end
            for _, cand in ipairs({"lib" .. _nm2 .. ".so", "lib" .. _nm2 .. ".a", _nm2}) do
              local p = _pd2 .. "/" .. tostring(_suf) .. "/" .. cand
              if file_exists(p) then _find_set(var, p); return end
            end
          end
        end
        for _, n in ipairs(names) do
          local _nm2 = tostring(n)
          if _nm2:sub(1, 2) == "-l" then _nm2 = _nm2:sub(3) end
          for _, cand in ipairs({"lib" .. _nm2 .. ".so", "lib" .. _nm2 .. ".a", _nm2}) do
            local p = _pd2 .. "/" .. cand
            if file_exists(p) then _find_set(var, p); return end
          end
        end
      end
    end
    if _no_default then
      _find_set(var, var .. "-NOTFOUND"); _scope_set(cur_scope(), var, var .. "-NOTFOUND")
      return
    end
    -- Compiler library search path first: CMake find_library locates
    -- the file even when linking it would fail on broken transitive
    -- dependencies. Ask the compiler instead of hardcoding dirs.
    for _, n in ipairs(names) do
      local _nm0 = tostring(n)
      if _nm0:sub(1, 2) == "-l" then _nm0 = _nm0:sub(3) end
      if _nm0 ~= "" and _nm0 ~= "-" and _nm0:sub(1, 1) ~= "-" then
        local _abs0 = S._resolve_lib_abs(_nm0)
        if _abs0 then
          _find_set(var, _abs0)
          _scope_set(cur_scope(), var, _abs0)
          return
        end
      end
    end
    -- Submit one link job per candidate name up front, then reap
    -- in order. The first hit wins, like the sequential probe.
    local _ljobs = nil
    if _async_enabled() then
      _ljobs = {}
      for _, n in ipairs(names) do
        local _nm = tostring(n)
        if _nm:sub(1, 2) == "-l" then _nm = _nm:sub(3) end
        if _nm ~= "" and _nm ~= "-" and _nm:sub(1, 1) ~= "-" then
          S._probe_stats.async = (S._probe_stats.async or 0) + 1
          _ljobs[#_ljobs+1] = {_nm, repl.probe_link_async(false, "int main(void){return 0;}\n", "-l" .. _nm)}
        end
      end
    end
    local _lidx = 0
    for _, n in ipairs(names) do
      local _nm = tostring(n)
      if _nm:sub(1, 2) == "-l" then _nm = _nm:sub(3) end
      if _nm ~= "" and _nm ~= "-" and _nm:sub(1, 1) ~= "-" then
      local code = "int main(void){return 0;}\n"
      local ok = false
      if _ljobs then
        _lidx = _lidx + 1
        local _entry = _ljobs[_lidx]
        if _entry and _entry[1] == _nm then local _o, _rc = repl.job_wait(_entry[2]); ok = (_rc == 0) end
      else
        S._probe_stats.sync = S._probe_stats.sync + 1
        ok = repl.probe_link(false, code, "-l" .. _nm)
      end
      if ok then
        local _abs = S._resolve_lib_abs(_nm)
        _find_set(var, _abs or ("-l" .. _nm))
        return
      end
      -- full path name?
      if tostring(n):sub(1,1) == "/" then
        S._probe_stats.sync = S._probe_stats.sync + 1
        local ok2 = repl.probe_link(false, code, '"' .. tostring(n) .. '"')
        if ok2 then _find_set(var, tostring(n)); return end
      end
      end
    end
    _find_set(var, var .. "-NOTFOUND"); _scope_set(cur_scope(), var, var .. "-NOTFOUND")
  elseif kind == "path" then
    -- CMAKE_PREFIX_PATH prefixes are searched before HINTS/PATHS, matching
    -- CMake search order. Join a root prefix "/" as "/include".
    for _, _pb in ipairs(_prefix_bases) do
      local _pdir = _prefix_join(_pb, "include")
      for _, n in ipairs(names) do
        if file_exists(_pdir .. "/" .. tostring(n)) then
          _find_set(var, _pdir); _scope_set(cur_scope(), var, _pdir); return
        end
      end
      for _, _suf in ipairs(suffixes) do
        local _cand = _pdir .. "/" .. tostring(_suf)
        for _, n in ipairs(names) do
          if file_exists(_cand .. "/" .. tostring(n)) then
            _find_set(var, _cand); _scope_set(cur_scope(), var, _cand); return
          end
        end
      end
    end
    -- Script-named HINTS/PATHS dirs first: a module that passes pkg-config
    -- dirs explicitly expects that exact dir back. PATH_SUFFIXES append
    -- below each hint dir; upstream returns the suffixed dir.
    local _path_alias = function(_p0)
      local _p = tostring(_p0):gsub("^/+", "/"):gsub("/+$", "")
      if _p == "/include" then return "/usr/include" end
      return _p0
    end
    for _pi, d in ipairs(paths) do
      for _, _pd in ipairs(list_of(tostring(d))) do
        local _pbase = _pd
        if not path_is_hint[_pi] then _pbase = _path_alias(_pd) end
        for _, n in ipairs(names) do
          if file_exists(_pbase .. "/" .. tostring(n)) then _find_set(var, _pbase); _scope_set(cur_scope(), var, _pbase); return end
        end
        for _, _suf in ipairs(suffixes) do
          local _cand = _pbase .. "/" .. tostring(_suf)
          for _, n in ipairs(names) do
            if file_exists(_cand .. "/" .. tostring(n)) then _find_set(var, _cand); _scope_set(cur_scope(), var, _cand); return end
          end
        end
      end
    end
    -- User-named -I dirs from CPPFLAGS/CFLAGS: if the header is there, report that dir
    -- (modules may read headers below the returned dir, so "." would break them).
    do
      local _flagstr = tostring(S.tc and S.tc.CPPFLAGS or "") .. " " .. tostring(S.tc and S.tc.CFLAGS or "") .. " " .. tostring(S.tc and S.tc.CXXFLAGS or "")
      for _d in _flagstr:gmatch("%-I([^%s]+)") do
        for _, n in ipairs(names) do
          if file_exists(_d .. "/" .. tostring(n)) then _find_set(var, _d); return end
        end
      end
    end
    -- find_path(VAR header.h ...): probe compile #include <header>
    for _, n in ipairs(names) do
      local code = "#include <" .. tostring(n) .. ">\nint main(void){return 0;}\n"
      S._probe_stats.sync = S._probe_stats.sync + 1
      if repl.probe_compile(false, code, "") then
        local _hdir = S._header_dir_for and S._header_dir_for(n)
        if _hdir then
          _find_set(var, _hdir); _scope_set(cur_scope(), var, _hdir); return
        end
        local _stem = tostring(n):gsub("%.h$", "")
        local _found_dir = nil
        for _, _pkg in ipairs({_stem, "lib" .. _stem, tostring(var):lower():gsub("_include.*$", ""):gsub("_path$", ""), tostring(var):lower()}) do
          local _pc = pkg_try(_pkg)
          if _pc then for _tok in _pc:gmatch("%S+") do if _tok:sub(1,2) == "-I" and file_exists(_tok:sub(3) .. "/" .. tostring(n)) then _found_dir = _tok:sub(3); break end end end
          if _found_dir then break end
        end
        if _found_dir then
          if _found_dir == "/include" or _found_dir:sub(1, 9) == "/include/" then _found_dir = "/usr" .. _found_dir end
          _find_set(var, _found_dir); _scope_set(cur_scope(), var, _found_dir); return
        end
        _find_set(var, ".")
        _scope_set(cur_scope(), var, ".")
        return
      end
    end
    -- Default search dirs (blog5): the compiler-reachable dirs in
    -- CPPFLAGS/LDFLAGS were probed above. The remaining generic
    -- candidates for headers: empty prefix ("/include/...") and
    -- /usr, /usr/local, honoring PATH_SUFFIXES. No scanning: fixed
    -- candidate dirs only, existence-checked. Sabotage installs
    -- headers under /include with the payload linked into /, so
    -- bare names resolve through "/" + suffix.
    for _, _base in ipairs({"/usr", "/", "/usr/local"}) do
      for _, n in ipairs(names) do
        if file_exists(_base .. "/include/" .. tostring(n)) then _find_set(var, _base .. "/include"); _scope_set(cur_scope(), var, _base .. "/include"); return end
        for _, _suf in ipairs(suffixes) do
          local _cand = _base .. "/include/" .. tostring(_suf)
          if file_exists(_cand .. "/" .. tostring(n)) then _find_set(var, _cand); _scope_set(cur_scope(), var, _cand); return end
          local _cand2 = _base .. "/" .. tostring(_suf)
          if file_exists(_cand2 .. "/" .. tostring(n)) then _find_set(var, _cand2); _scope_set(cur_scope(), var, _cand2); return end
        end
      end
    end
    _find_set(var, var .. "-NOTFOUND"); _scope_set(cur_scope(), var, var .. "-NOTFOUND")
  elseif kind == "file" then
    for _, n in ipairs(names) do
      if file_exists(tostring(n)) then _find_set(var, tostring(n)); return end
      for _, d in ipairs(paths) do if file_exists(d .. "/" .. tostring(n)) then _find_set(var, d .. "/" .. tostring(n)); return end end
    end
    _find_set(var, var .. "-NOTFOUND"); _scope_set(cur_scope(), var, var .. "-NOTFOUND")
  end
end
reg("find_library", function(args) find_kind(args, "library") end)
reg("find_path", function(args) find_kind(args, "path") end)
reg("find_program", function(args) find_kind(args, "program") end)
reg("find_file", function(args) find_kind(args, "file") end)
reg("find_package_handle_standard_args", function(args)
  local pkg = args[1]
  local up = tostring(pkg):upper()
  -- args: REQUIRED_VARS v1 v2... [VERSION_VAR x] [REASON_FAILURE_MESSAGE m] [HANDLE_COMPONENTS]
  local reqvars = {}; local version_var = nil; local handle_comps = false; local _found_var = nil
  -- Extended signature starts with a keyword; the old signature has
  -- a failure message as arg 2 followed by required variables starting
  -- at arg 3 (GTK2 uses the old form). Never treat the message as a
  -- required variable.
  local _kw = {
    CONFIG_MODE=true, HANDLE_COMPONENTS=true, NAME_MISMATCHED=true,
    HANDLE_VERSION_RANGE=true, FAIL_MESSAGE=true, REASON_FAILURE_MESSAGE=true,
    VERSION_VAR=true, FOUND_VAR=true, REQUIRED_VARS=true,
  }
  if not _kw[tostring(args[2] or "")] then
    for i = 3, #args do reqvars[#reqvars+1] = args[i] end
  else
    local i = 2
    while i <= #args do
      local a = tostring(args[i] or "")
      if a == "REQUIRED_VARS" then
        i = i + 1
        while i <= #args and not _kw[tostring(args[i] or "")] do
          reqvars[#reqvars+1] = args[i]
          i = i + 1
        end
      elseif a == "VERSION_VAR" then version_var = args[i+1]; i = i + 2
      elseif a == "FOUND_VAR" then _found_var = args[i+1]; i = i + 2
      elseif a == "FAIL_MESSAGE" or a == "REASON_FAILURE_MESSAGE" then i = i + 2
      elseif a == "HANDLE_COMPONENTS" then handle_comps = true; i = i + 1
      else i = i + 1 end
    end
  end
  local function _fphsa_ok(_el)
    if _el == nil then return false end
    local _s = tostring(_el)
    if _s == "" or _s:find("NOTFOUND", 1, true) then return false end
    local _u = _s:upper()
    if _u == "OFF" or _u == "FALSE" or _u == "0" or _u == "NO" or _u == "N" or _u == "IGNORE" then return false end
    return true
  end
  local allfound = true
  for _, v in ipairs(reqvars) do
    if v ~= nil and tostring(v) ~= "" and tostring(v) ~= "\001EMPTY\001" then
    local val = get_var(v)
    -- A list value counts as found when any element is a real
    -- path or flag. Upstream tests the variable value as a
    -- whole; a NOTFOUND element inside a longer list must not
    -- fail the package when real entries exist beside it.
    local _okv = false
    if val ~= nil and tostring(val) ~= "" then
      for _, _el in ipairs(list_of(tostring(val))) do
        if _fphsa_ok(_el) then _okv = true; break end
      end
      if not _okv and _fphsa_ok(val) then _okv = true end
    end
    if not _okv then allfound = false end
    end
  end
  set_var(up .. "_FOUND", allfound and "TRUE" or "FALSE")
  _scope_set(cur_scope(), up .. "_FOUND", allfound and "TRUE" or "FALSE")
  if pkg ~= up then set_var(pkg .. "_FOUND", allfound and "TRUE" or "FALSE"); _scope_set(cur_scope(), pkg .. "_FOUND", allfound and "TRUE" or "FALSE") end
  if handle_comps then
    local comps = list_of(get_var(up .. "_FIND_COMPONENTS") or get_var(pkg .. "_FIND_COMPONENTS"))
    local allc = true
    for _, c in ipairs(comps) do
      local cv = get_var(up .. "_" .. c:upper() .. "_FOUND")
      if not truthy(cv) then
        -- synthesize from <UP>_<COMP>_LIBRARY style vars
        if get_var(up .. "_" .. c:upper() .. "_LIBRARY") or get_var(up .. "_" .. c:upper() .. "_INCLUDE_DIR") then
          _scope_set(cur_scope(), up .. "_" .. c:upper() .. "_FOUND", "TRUE")
        else allc = false; _scope_set(cur_scope(), up .. "_" .. c:upper() .. "_FOUND", "FALSE") end
      end
    end
    if not allc then set_var(up .. "_FOUND", "FALSE"); _scope_set(cur_scope(), up .. "_FOUND", "FALSE") end
  end
  if _found_var then
    local _fv = get_var(up .. "_FOUND")
    if handle_comps then _fv = get_var(up .. "_FOUND") end
    set_var(_found_var, _fv or "FALSE")
    _scope_set(cur_scope(), _found_var, _fv or "FALSE")
  end
  if args[2] == "REQUIRED" then end
  if not allfound then
    -- if caller used find_package(REQUIRED), our find_package wrapper already fails; FPHSA itself only sets FOUND
  end
end)
reg("find_dependency", function(args)
  -- used inside Config files: find_package(pkg ...)
  commands["find_package"](args, nil)
end)
local _pkg_memo = {}
local _pkg_stats = {hit=0, miss=0}
S._pkg_stats = _pkg_stats
local function _pkg_cached(args_str)
  local _h = _pkg_memo[args_str]
  if _h ~= nil then _pkg_stats.hit = _pkg_stats.hit + 1; return _h.out, _h.rc end
  _pkg_stats.miss = _pkg_stats.miss + 1
  return nil, nil
end
local function _pkg_store(args_str, out, rc)
  _pkg_memo[args_str] = {out = out or "", rc = rc or -1}
end
local function _pkg_run(args_str)
  local _o, _r = _pkg_cached(args_str)
  if _o ~= nil then return _o, _r end
  if _async_enabled() then
    local _j = __CFK_PKG_ASYNC__(args_str)
    local _out2, _rc2 = repl.job_wait(_j)
    _pkg_store(args_str, _out2, _rc2)
    return _out2, _rc2
  end
  local _out3, _rc3 = __CFK_PKG_SYNC__(args_str)
  _pkg_store(args_str, _out3, _rc3)
  return _out3, _rc3
end
reg("pkg_check_modules", function(args)
  -- pkg_check_modules(PREFIX [REQUIRED] [QUIET] pkg1 pkg2...)
  local prefix = args[1]
  local required = false; local quiet = false; local imported_target = false
  local pkgs = {}
  for i = 2, #args do
    if args[i] == "REQUIRED" then required = true
    elseif args[i] == "QUIET" then quiet = true
    elseif args[i] == "IMPORTED_TARGET" then imported_target = true
    elseif args[i] == "GLOBAL" or args[i] == "NO_CMAKE_PATH" or args[i] == "NO_CMAKE_ENVIRONMENT_PATH" then
    else pkgs[#pkgs+1] = args[i] end
  end
  local allfound = true
  local incs, libs, libdirs, defs, ldopts = {}, {}, {}, {}, {}
  local cflags_tokens, ldflags_tokens, libnames = {}, {}, {}
  -- Split version constraints glued to the package name: "xcb>=1.6" is
  -- one CMake arg but three pkg-config args (name, op, version).
  local _pkgs2 = {}
  for _, _p0 in ipairs(pkgs) do
    local _nm0, _op0, _ver0 = tostring(_p0):match("^([^<>=!~]+)([><=!]+)(.*)$")
    if _nm0 and _op0 and _ver0 and _ver0 ~= "" then
      _pkgs2[#_pkgs2+1] = _nm0; _pkgs2[#_pkgs2+1] = _op0; _pkgs2[#_pkgs2+1] = _ver0
    else
      _pkgs2[#_pkgs2+1] = _p0
    end
  end
  pkgs = _pkgs2
  -- pkg-config parses "name >= ver" as ONE argv entry joined by
  -- spaces only through shell word handling of a single quoted
  -- argument. Three separate argv tokens fail on this pkg-config
  -- build. Rejoin each (name, op, ver) triple into one quoted
  -- shell word with spaces around the operator.
  local _pc_one = ""
  do
    local _pi2 = 1
    while _pi2 <= #pkgs do
      local _op2 = pkgs[_pi2+1]
      if _op2 ~= nil and tostring(_op2):match("^[<>=!~]") and pkgs[_pi2+2] ~= nil then
        _pc_one = _pc_one .. " '" .. tostring(pkgs[_pi2]) .. " " .. tostring(_op2) .. " " .. tostring(pkgs[_pi2+2]) .. "'"
        _pi2 = _pi2 + 3
      else
        _pc_one = _pc_one .. " " .. tostring(pkgs[_pi2])
        _pi2 = _pi2 + 1
      end
    end
  end
  local _pc_all_args = "--cflags --libs" .. _pc_one
  for _pi, p in ipairs(pkgs) do
    local out, rc
    if _pi == 1 then
      local _co, _crc = _pkg_cached(_pc_all_args)
      if _co ~= nil then out, rc = _co, _crc
      elseif _async_enabled() then
        out, rc = repl.job_wait(__CFK_PKG_ASYNC__(_pc_all_args)); _pkg_store(_pc_all_args, out, rc)
      else
        out, rc = __CFK_PKG_SYNC__(_pc_all_args); _pkg_store(_pc_all_args, out, rc)
      end
    else out, rc = "", 0 end
    if rc ~= 0 or not out then allfound = false
    elseif _pi > 1 and out == "" then -- constraint tokens share the first call result
    elseif out == "" then allfound = false
    else
      for tok in out:gmatch("%S+") do
        if tok:sub(1,2) == "-I" then incs[#incs+1] = tok:sub(3); cflags_tokens[#cflags_tokens+1] = tok
        elseif tok:sub(1,2) == "-L" then libdirs[#libdirs+1] = tok:sub(3); ldflags_tokens[#ldflags_tokens+1] = tok
        elseif tok:sub(1,2) == "-l" then libs[#libs+1] = tok; ldflags_tokens[#ldflags_tokens+1] = tok; libnames[#libnames+1] = tok:sub(3)
        elseif tok:sub(1,2) == "-D" then defs[#defs+1] = tok; cflags_tokens[#cflags_tokens+1] = tok
        elseif tok == "-pthread" or tok:match("^%-[fmWOg]" ) and not tok:match("^%-Wl,") then defs[#defs+1] = tok; cflags_tokens[#cflags_tokens+1] = tok
        elseif tok:sub(1,1) == "-" then ldopts[#ldopts+1] = tok
        else libs[#libs+1] = tok; ldflags_tokens[#ldflags_tokens+1] = tok; libnames[#libnames+1] = tok end
      end
    end
  end
  -- Resolve -l tokens to absolute paths for *_LINK_LIBRARIES and imported targets,
  -- matching FindPkgConfig (modules such as FindVAAPI inspect filenames).
  local _resolved_libs = {}
  for _, _lb in ipairs(libs) do
    local _ls = tostring(_lb)
    if _ls:sub(1, 2) == "-l" then
      local _nm = _ls:sub(3)
      local _abs = nil
      for _, _d in ipairs(libdirs) do
        local _dd = tostring(_d)
        for _, _ext in ipairs({".so", ".a"}) do
          local _cand = _dd .. "/lib" .. _nm .. _ext
          if file_exists(_cand) then _abs = _cand; break end
        end
        if _abs then break end
      end
      if not _abs then _abs = S._resolve_lib_abs(_nm) end
      _resolved_libs[#_resolved_libs+1] = _abs or _ls
    else
      _resolved_libs[#_resolved_libs+1] = _ls
    end
  end
  set_var(prefix .. "_INCLUDE_DIRS", join_list(incs))
  set_var(prefix .. "_LIBRARIES", join_list(libnames))
  set_var(prefix .. "_LINK_LIBRARIES", join_list(_resolved_libs))
  set_var(prefix .. "_LIBRARY_DIRS", join_list(libdirs))
  set_var(prefix .. "_LDFLAGS", join_list(ldflags_tokens))
  set_var(prefix .. "_CFLAGS", join_list(cflags_tokens))
  set_var(prefix .. "_CFLAGS_OTHER", join_list(defs))
  set_var(prefix .. "_LDFLAGS_OTHER", join_list(ldopts))
  -- Upstream FindPkgConfig also exposes the raw pkg-config variables
  -- as <prefix>_<varname> for every variable defined in the .pc file
  -- (includedir, libdir, prefix, ...). Probe the common ones per
  -- package name token. Modules read ${PC_FOO_INCLUDEDIR} style vars.
  do
    local _pcnames = {}
    local _pcseen = {}
    do
      local _qi = 1
      while _qi <= #pkgs do
        local _op3 = pkgs[_qi+1]
        if _op3 ~= nil and tostring(_op3):match("^[<>=!~]") and pkgs[_qi+2] ~= nil then
          local _nm3 = tostring(pkgs[_qi])
          if not _pcseen[_nm3] then _pcseen[_nm3] = true; _pcnames[#_pcnames+1] = _nm3 end
          _qi = _qi + 3
        else
          local _pns = tostring(pkgs[_qi])
          if not _pcseen[_pns] then _pcseen[_pns] = true; _pcnames[#_pcnames+1] = _pns end
          _qi = _qi + 1
        end
      end
    end
    for _, _pn in ipairs(_pcnames) do
      for _, _vn in ipairs({"includedir", "libdir", "prefix", "exec_prefix", "bindir", "datadir", "datarootdir", "includedir", "infodir", "mandir", "sysconfdir", "localstatedir", "sharedstatedir", "libexecdir"}) do
        local _vo, _vrc = _pkg_run("--variable=" .. _vn .. " " .. _pn)
        if _vrc == 0 and _vo and _vo ~= "" then
          local _vv = tostring(_vo):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\r\n]+", ";")

          if _vv ~= "" then set_var(prefix .. "_" .. _vn:upper(), _vv) end
        end
      end
    end
  end
  do
    local _vout, _vrc
    -- Version probe needs plain package names only. Constraint
    -- tokens (name, op, ver triples) break --modversion parsing
    -- on this pkg-config build. Filter to names like the
    -- variable probe above.
    local _vnames = {}
    do
      local _vi = 1
      while _vi <= #pkgs do
        local _op4 = pkgs[_vi+1]
        if _op4 ~= nil and tostring(_op4):match("^[<>=!~]") and pkgs[_vi+2] ~= nil then
          local _nm4 = tostring(pkgs[_vi])
          local _dup4 = false
          for _, _e in ipairs(_vnames) do if _e == _nm4 then _dup4 = true; break end end
          if not _dup4 then _vnames[#_vnames+1] = _nm4 end
          _vi = _vi + 3
        else
          local _nm4 = tostring(pkgs[_vi])
          local _dup4 = false
          for _, _e in ipairs(_vnames) do if _e == _nm4 then _dup4 = true; break end end
          if not _dup4 then _vnames[#_vnames+1] = _nm4 end
          _vi = _vi + 1
        end
      end
    end
    _vout, _vrc = _pkg_run("--modversion " .. table.concat(_vnames, " "))
    if _vrc == 0 and _vout then
      local _vv = tostring(_vout):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\r\n]+", ";")
      local _parts = list_of(_vv)
      set_var(prefix .. "_VERSION", _parts[1] or _vv)
    end
  end
  set_var(prefix .. "_FOUND", allfound and "TRUE" or "FALSE")
  _scope_set(cur_scope(), prefix .. "_FOUND", allfound and "TRUE" or "FALSE")
  if imported_target and allfound then
    -- PkgConfig::PREFIX imported target (upstream FindPkgConfig sets
    -- include dirs, resolved libs, CFLAGS_OTHER as compile options and
    -- LDFLAGS_OTHER as link options; no link directories).
    local _tname = "PkgConfig::" .. tostring(prefix)
    if not targets[resolve_target(_tname)] then
      local _it = add_target(_tname, "UNKNOWN", {})
      _it.imported = true
      local _alibs = _resolved_libs
      _it.props.INTERFACE_LINK_LIBRARIES = join_list(_alibs)
      _it.props.INTERFACE_INCLUDE_DIRECTORIES = join_list(incs)
      if #defs > 0 then _it.props.INTERFACE_COMPILE_OPTIONS = join_list(defs) end
      if #ldopts > 0 then _it.props.INTERFACE_LINK_OPTIONS = join_list(ldopts) end
      _it.link_libs = {}; _it.link_libs_pub = {}
      for _, _x in ipairs(_alibs) do _it.link_libs[#_it.link_libs+1] = _x; _it.link_libs_pub[#_it.link_libs_pub+1] = _x end
      _it.includes_pub = {}
      for _, _x in ipairs(incs) do _it.includes_pub[#_it.includes_pub+1] = tostring(_x) end
      _it.opts_pub = {}
      for _, _x in ipairs(defs) do _it.opts_pub[#_it.opts_pub+1] = tostring(_x) end
      _it.linkopts_pub = {}
      for _, _x in ipairs(ldopts) do _it.linkopts_pub[#_it.linkopts_pub+1] = tostring(_x) end
    end
  end
  if required and not allfound then fatal("pkg_check_modules(" .. prefix .. " REQUIRED) failed for: " .. table.concat(pkgs, " ")) end
end)
reg("pkg_search_module", function(args) commands["pkg_check_modules"](args, nil) end)
reg("pkg_get_variable", function(args)
  local var = args[1]; local pkg = args[2]; local name = args[3]
  local a = "--variable=" .. tostring(name) .. " " .. tostring(pkg)
  local out, rc = _pkg_run(a)
  if rc ~= 0 or not out then set_var(tostring(var), ""); _scope_set(cur_scope(), tostring(var), ""); return end
  local v = tostring(out):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\r\n]+", ";")
  set_var(tostring(var), v)
  _scope_set(cur_scope(), tostring(var), v)
end)

-- ============ install ============
local function parse_install_args(args)
  -- returns record
  local rec = {dir = cur_dir()}
  local mode = nil
  local kind = args[1]
  rec.kind = kind
  if kind == "TARGETS" then rec.targets = {}; mode = "TARGETS"
  elseif kind == "FILES" then rec.files = {}; mode = "FILES"
  elseif kind == "PROGRAMS" then rec.files = {}; rec.programs = true; rec.kind = "FILES"; mode = "FILES"
  elseif kind == "DIRECTORY" then rec.directories = {}; mode = "DIRECTORY" end
  local i = 2
  local cur_list = nil
  local section = nil
  if kind == "CODE" then rec.code = args[2]; i = 3
  elseif kind == "SCRIPT" then rec.script = args[2]; i = 3 end
  while i <= #args do
    local a = args[i]
    if a == "TARGETS" then rec.targets = rec.targets or {}; mode = "TARGETS"; i = i + 1
    elseif a == "FILES" then rec.files = rec.files or {}; mode = "FILES"; i = i + 1
    elseif a == "PROGRAMS" then rec.files = rec.files or {}; rec.programs = true; rec.kind = "FILES"; mode = "FILES"; i = i + 1
    elseif a == "DIRECTORY" then rec.directories = rec.directories or {}; mode = "DIRECTORY"; i = i + 1
    elseif a == "DESTINATION" then rec.destination = args[i+1]; i = i + 2; mode = nil
    elseif a == "EXPORT" then rec.export = args[i+1]; i = i + 2
    elseif a == "ARCHIVE" or a == "LIBRARY" or a == "RUNTIME" or a == "OBJECTS" or a == "FRAMEWORK" or a == "BUNDLE" or a == "PUBLIC_HEADER" or a == "PRIVATE_HEADER" or a == "RESOURCE" or a == "INCLUDES" then
      local destkey = a
      if kind == "TARGETS" and a ~= "INCLUDES" then section = a else section = nil end
      if args[i+1] == "DESTINATION" then
        if a == "INCLUDES" then rec.INCLUDES_DEST = args[i+2] or "include"
        else rec[a] = args[i+2] or ""
        end
        i = i + 3
      else
        if a == "INCLUDES" then rec.INCLUDES_DEST = ""
        else rec[a] = "" end
        i = i + 1
      end
      mode = nil
    elseif a == "PERMISSIONS" then
      rec.permissions = rec.permissions or {}
      i = i + 1
      while i <= #args and args[i]:match("^[A-Z_]+$") and args[i] ~= "DESTINATION" and args[i] ~= "FILES" do rec.permissions[#rec.permissions+1] = args[i]; i = i + 1 end
    elseif a == "CONFIGURATIONS" then i = i + 2
    elseif a == "COMPONENT" then
      local c = args[i+1]
      rec.component = c
      if kind == "TARGETS" and section then rec[section .. "_COMPONENT"] = c end
      i = i + 2
    elseif a == "NAMELINK_COMPONENT" then
      rec.NAMELINK_COMPONENT = args[i+1]
      i = i + 2
    elseif a == "NAMELINK_ONLY" or a == "NAMELINK_SKIP" then i = i + 1
    elseif a == "USE_SOURCE_PERMISSIONS" then rec.use_source_permissions = true; i = i + 1
    elseif a == "FILES_MATCHING" then rec.files_matching = true; i = i + 1
    elseif a == "PATTERN" then
      rec.patterns = rec.patterns or {}
      local _excl = args[i+2] == "EXCLUDE"
      rec.patterns[#rec.patterns+1] = {kind = "PATTERN", pat = args[i+1] or "", exclude = _excl}
      if _excl then i = i + 3 else i = i + 2 end
    elseif a == "PATTERN_EXCLUDE" then
      rec.patterns = rec.patterns or {}
      rec.patterns[#rec.patterns+1] = {kind = "PATTERN", pat = args[i+1] or "", exclude = true}
      i = i + 2
    elseif a == "REGEX" then
      rec.patterns = rec.patterns or {}
      local _excl = args[i+2] == "EXCLUDE"
      rec.patterns[#rec.patterns+1] = {kind = "REGEX", pat = args[i+1] or "", exclude = _excl}
      if _excl then i = i + 3 else i = i + 2 end
    elseif a == "CODE" then rec.code = args[i+1]; i = i + 2
    elseif a == "SCRIPT" then rec.script = args[i+1]; i = i + 2
    elseif a == "TYPE" then rec.type = args[i+1]; i = i + 2
    elseif a == "RENAME" then rec.rename = args[i+1]; i = i + 2
    elseif a == "OPTIONAL" then rec.optional = true; i = i + 1
    elseif a == "MESSAGE_NEVER" or a == "MESSAGE_LAZY" or a == "EXCLUDE_FROM_ALL" or a == "IMPORTED_RUNTIME_ARTIFACTS" then i = i + 1
    elseif a == "EXPORT_PACKAGE_DEPENDENCIES" then i = i + 1
    else
      if a ~= "" then
        if mode == "TARGETS" then for _, part in ipairs(list_of(a)) do rec.targets[#rec.targets+1] = part end
        elseif mode == "FILES" then for _, part in ipairs(list_of(a)) do rec.files[#rec.files+1] = part end
        elseif mode == "DIRECTORY" then for _, part in ipairs(list_of(a)) do rec.directories[#rec.directories+1] = part end end
      end
      i = i + 1
    end
  end
  rec.raw_args = args
  if rec.kind == "TARGETS" then
    for _, _tn in ipairs(rec.targets or {}) do
      local _tt = targets[_tn]
      if not _tt and alias_map and alias_map[_tn] then _tt = targets[alias_map[_tn]] end
      if _tt then _tt._installed = true end
    end
  end
  if rec.export then
    -- register export set members
    S.exports = S.exports or {}
    local found = nil
    for _, e in ipairs(S.exports) do if e.name == rec.export then found = e end end
    if not found then found = {name = rec.export, targets = {}}; S.exports[#S.exports+1] = found end
    for _, t in ipairs(rec.targets or {}) do found.targets[#found.targets+1] = t end
  end
  installs[#installs+1] = rec
  return rec
end
reg("install", function(args)
  if cur_dir().exclude_from_all then return end
  local kind = args[1]
  if kind == "EXPORT" then
    -- install(EXPORT export_name DESTINATION dir [NAMESPACE ns] [FILE fname])
    local rec = {kind = "EXPORT_INSTALL", export = args[2], destination = nil, namespace = "", dir = cur_dir(), targets = {}}
    for i = 3, #args do
      if args[i] == "DESTINATION" then rec.destination = args[i+1]
      elseif args[i] == "NAMESPACE" then rec.namespace = args[i+1]
      elseif args[i] == "FILE" then rec.file = args[i+1] end
    end
    S.exports = S.exports or {}
    local found = nil
    for _, e in ipairs(S.exports) do if e.name == rec.export then found = e end end
    if not found then found = {name = rec.export, targets = {}}; S.exports[#S.exports+1] = found end
    rec.export_rec = found
    found._rec = rec
    rec._export_set = found
    installs[#installs+1] = rec
    return
  end
  parse_install_args(args)
end)

-- ============ builtin variables / init ============
local function init_state(tc, defines)
  S.tc = tc or {}
  scopes = {_scope_new(false)} -- root scope
  cache_vars = {}
  cache_meta = {}
  cache_order = {}
  -- Reconfigure: reload prior cache from config.mak. Oracle keeps
  -- cache entries across runs; option() defaults must not override
  -- a prior -D. Neovim third-party relies on this (pass1
  -- -DUSE_BUNDLED=OFF, pass2 no -D must still read OFF). Command
  -- line -D wins over the file. Lines are KEY=value, sorted,
  -- written by the emitter below. Skip non-cache lines: CC/CXX/
  -- CFLAGS and friends are toolchain/env, not cache entries.
  do
    local _cmf = io.open(CFAKE_BUILDDIR .. "/config.mak", "r")
    if _cmf then
      local _skip = {CC=1, CXX=1, HOSTCC=1, HOSTCXX=1, CPPFLAGS=1, CFLAGS=1,
        CXXFLAGS=1, ASMFLAGS=1, LDFLAGS=1, AR=1, RANLIB=1, STRIP=1,
        CROSS_COMPILE=1, PKG_CONFIG=1, PKG_CONFIG_LIBDIR=1,
        PKG_CONFIG_SYSROOT_DIR=1, CFAKE_SRCDIR=1, CFAKE_BUILDDIR=1,
        prefix=1, VERBOSE=1, CMAKE_SYSTEM_TRIPLET=1,
        CMAKE_HOST_SYSTEM_TRIPLET=1,
        CMAKE_SYSTEM_NAME=1, CMAKE_SYSTEM_PROCESSOR=1,
        CMAKE_SYSTEM_VERSION=1, CMAKE_SYSTEM=1,
        CMAKE_HOST_SYSTEM_NAME=1, CMAKE_HOST_SYSTEM_PROCESSOR=1,
        CMAKE_HOST_SYSTEM_VERSION=1, CMAKE_HOST_SYSTEM=1,
        CMAKE_CROSSCOMPILING=1, UNIX=1, APPLE=1, WIN32=1,
        CYGWIN=1, MSYS=1, MINGW=1, CMAKE_DL_LIBS=1,
        CMAKE_THREAD_LIBS_INIT=1}
      for _line in _cmf:lines() do
        local _k, _v = _line:match("^([A-Za-z0-9_]+)=(.*)$")
        if _k and not _skip[_k] and not _line:match("^export ") then
          -- Cache entries are not normal variables; leave root scope
          -- free of shadows so CACHE FORCE updates are visible.
          cache_vars[_k] = _v
        end
      end
      _cmf:close()
    end
  end
  -- predefine from -D
  for k, v in pairs(defines or {}) do
    cache_vars[k] = tostring(v)
    _scope_set(scopes[1], k, tostring(v))
    cache_note(k, nil, "", "define")
  end
  local root = scopes[1]
  _scope_set(root, "CMAKE_SOURCE_DIR", CFAKE_SRCDIR)
  _scope_set(root, "CMAKE_BINARY_DIR", CFAKE_BUILDDIR)
  _scope_set(root, "CMAKE_CURRENT_SOURCE_DIR", CFAKE_SRCDIR)
  _scope_set(root, "CMAKE_CURRENT_BINARY_DIR", CFAKE_BUILDDIR)
  _scope_set(root, "CMAKE_CURRENT_LIST_DIR", CFAKE_SRCDIR)
  _scope_set(root, "CMAKE_CURRENT_LIST_FILE", CFAKE_SRCDIR .. "/CMakeLists.txt")
  _scope_set(root, "CMAKE_PROJECT_NAME", "")
  _scope_set(root, "CMAKE_VERSION", "3.31.8")
  _scope_set(root, "CMAKE_MAJOR_VERSION", "3")
  _scope_set(root, "CMAKE_MINOR_VERSION", "31")
  _scope_set(root, "CMAKE_PATCH_VERSION", "8")
  _scope_set(root, "CMAKE_COMMAND", CFAKE_EXE_PATH or "cfake")
  _scope_set(root, "CMAKE_ROOT", cache_vars["CMAKE_ROOT"] or (CFAKE_SHARE or ""))
  _scope_set(root, "CMAKE_MODULES_DIR", root["CMAKE_ROOT"] .. "/modules")
  _scope_set(root, "CMAKE_CTEST_COMMAND", "ctest")
  _scope_set(root, "CMAKE_MAKE_PROGRAM", "make")
  _scope_set(root, "CMAKE_INSTALL_PREFIX", cache_vars["CMAKE_INSTALL_PREFIX"] or "/usr/local")
  -- Keep the prefix verbatim for script semantics. A user prefix of
  -- "/" stays "/". Sabotage scripts pass an empty prefix for root
  -- installs; empty stays empty. Trailing "/." components normalize
  -- away, so "/usr/." reads as "/usr". The emitter treats an empty
  -- prefix as root-relative, so no absolute-path join ever sees a
  -- doubled slash from a "/" prefix held here.
  local function norm_prefix(p)
    p = p:gsub("/%.$", "")
    if p == "." then return "" end
    return p
  end
  _scope_set(root, "CMAKE_INSTALL_PREFIX", norm_prefix(root["CMAKE_INSTALL_PREFIX"] or ""))
  cache_vars["CMAKE_INSTALL_PREFIX"] = root["CMAKE_INSTALL_PREFIX"]
  -- compiler / flags from env (blog5): required first, user last at emit time.
  _scope_set(root, "CMAKE_AR", tc.AR or "ar")
  _scope_set(root, "CMAKE_RANLIB", tc.RANLIB or "ranlib")
  -- Multi-word compilers ("ccache gcc"): oracle stores the first
  -- word in CMAKE_<LANG>_COMPILER and the rest (leading space
  -- included) in CMAKE_<LANG>_COMPILER_ARG1. Scripts embed the
  -- compiler quoted ("${CMAKE_CXX_COMPILER}" -E ...) for perl
  -- code generators (WebKit). Emit uses tc.CC/tc.CXX (full string)
  -- so compile lines carry the launcher plus the real compiler.
  -- A launcher-only preprocessor string ("ccache" -E ...) fails
  -- in ccache itself; oracle has the same WebKit+ccache flaw, so
  -- the split form stays oracle-faithful. Build WebKit without
  -- the ccache prefix (butch-one-nocache).
  local function _split_compiler(_full, _def)
    local _s = tostring(_full or _def)
    local _sp = _s:find(" ", 1, true)
    if _sp then return _s:sub(1, _sp - 1), _s:sub(_sp) end
    return _s, ""
  end
  local _cc_c, _cc_a = _split_compiler(tc.CC, "cc")
  local _cxx_c, _cxx_a = _split_compiler(tc.CXX, "c++")
  _scope_set(root, "CMAKE_C_COMPILER", _cc_c)
  _scope_set(root, "CMAKE_C_COMPILER_ARG1", _cc_a)
  _scope_set(root, "CMAKE_CXX_COMPILER", _cxx_c)
  _scope_set(root, "CMAKE_CXX_COMPILER_ARG1", _cxx_a)
  _scope_set(root, "CMAKE_C_COMPILER_ID", cache_vars["CMAKE_C_COMPILER_ID"] or tc.CMAKE_C_COMPILER_ID or "Unknown")
  _scope_set(root, "CMAKE_CXX_COMPILER_ID", cache_vars["CMAKE_CXX_COMPILER_ID"] or tc.CMAKE_CXX_COMPILER_ID or "Unknown")
  _scope_set(root, "CMAKE_C_COMPILER_SIMULATE_ID", cache_vars["CMAKE_C_COMPILER_SIMULATE_ID"] or tc.CMAKE_C_COMPILER_SIMULATE_ID or "")
  _scope_set(root, "CMAKE_CXX_COMPILER_SIMULATE_ID", cache_vars["CMAKE_CXX_COMPILER_SIMULATE_ID"] or tc.CMAKE_CXX_COMPILER_SIMULATE_ID or "")
  _scope_set(root, "CMAKE_C_COMPILER_VERSION", cache_vars["CMAKE_C_COMPILER_VERSION"] or tc.CMAKE_C_COMPILER_VERSION or "")
  _scope_set(root, "CMAKE_CXX_COMPILER_VERSION", cache_vars["CMAKE_CXX_COMPILER_VERSION"] or tc.CMAKE_CXX_COMPILER_VERSION or "")
  -- Oracle: CMAKE_<LANG>_FLAGS normal value = -D cache value when
  -- given, else $ENV{<LANG>FLAGS}. Script appends extend the normal
  -- value; emitter merges env + live + cache (see _live_flags).
  -- Seeding env unconditionally here overwrote the -D scope value,
  -- so get_var returned env and script appends built on env only,
  -- losing -std=gnu++98 (mysql enum-class-byte failure).
  _scope_set(root, "CMAKE_C_FLAGS", cache_vars["CMAKE_C_FLAGS"] ~= nil and cache_vars["CMAKE_C_FLAGS"] or (tc.CFLAGS or ""))
  _scope_set(root, "CMAKE_CXX_FLAGS", cache_vars["CMAKE_CXX_FLAGS"] ~= nil and cache_vars["CMAKE_CXX_FLAGS"] or (tc.CXXFLAGS or ""))
  _scope_set(root, "CMAKE_EXE_LINKER_FLAGS", cache_vars["CMAKE_EXE_LINKER_FLAGS"] ~= nil and cache_vars["CMAKE_EXE_LINKER_FLAGS"] or (tc.LDFLAGS or ""))
  _scope_set(root, "CMAKE_SHARED_LINKER_FLAGS", cache_vars["CMAKE_SHARED_LINKER_FLAGS"] ~= nil and cache_vars["CMAKE_SHARED_LINKER_FLAGS"] or (tc.LDFLAGS or ""))
  _scope_set(root, "CMAKE_MODULE_LINKER_FLAGS", cache_vars["CMAKE_MODULE_LINKER_FLAGS"] ~= nil and cache_vars["CMAKE_MODULE_LINKER_FLAGS"] or (tc.LDFLAGS or ""))
  -- CMAKE_BUILD_TYPE is unset until -D, project() (which seeds the empty
  -- cache entry like CMake), or a script sets it. repl_main chooses the
  -- cfake default after configure when it is still empty.
  if cache_vars["CMAKE_BUILD_TYPE"] ~= nil then
    _scope_set(root, "CMAKE_BUILD_TYPE", cache_vars["CMAKE_BUILD_TYPE"])
  end
  _scope_set(root, "CMAKE_VERBOSE_MAKEFILE", cache_vars["CMAKE_VERBOSE_MAKEFILE"] or "OFF")
  _scope_set(root, "CMAKE_FIND_ROOT_PATH", cache_vars["CMAKE_FIND_ROOT_PATH"] or "")
  -- Platform identity (target vs host) comes from C probes of the compilers'
  -- own predefined macros (CC for target, HOSTCC for host). Never uname:
  -- uname describes the machine running cfake, which is the host even
  -- while cross-compiling, so it would give the wrong target answer.
  -- -DCMAKE_SYSTEM_NAME=.../-DCMAKE_SYSTEM_PROCESSOR=... on the command line
  -- win over the probe, exactly as a toolchain file wins in upstream cmake.
  local _sysname = cache_vars["CMAKE_SYSTEM_NAME"] or tc.TARGET_NAME or "Generic"
  local _sysproc = cache_vars["CMAKE_SYSTEM_PROCESSOR"] or tc.TARGET_PROCESSOR or "unknown"
  local _sysver = cache_vars["CMAKE_SYSTEM_VERSION"] or ""
  local _explicit_system = cache_vars["CMAKE_SYSTEM_NAME"] ~= nil
  _scope_set(root, "CMAKE_SYSTEM_NAME", _sysname)
  _scope_set(root, "CMAKE_SYSTEM_PROCESSOR", _sysproc)
  _scope_set(root, "CMAKE_SYSTEM_VERSION", _sysver)
  _scope_set(root, "CMAKE_SYSTEM", (_sysver ~= "" and (_sysname .. "-" .. _sysver)) or _sysname)
  _scope_set(root, "CMAKE_HOST_SYSTEM_NAME", tc.HOST_NAME or _sysname)
  _scope_set(root, "CMAKE_HOST_SYSTEM_PROCESSOR", tc.HOST_PROCESSOR or _sysproc)
  _scope_set(root, "CMAKE_HOST_SYSTEM_VERSION", "")
  _scope_set(root, "CMAKE_HOST_SYSTEM", root["CMAKE_HOST_SYSTEM_NAME"])
  _scope_set(root, "CMAKE_CROSSCOMPILING", (_explicit_system or tc.CROSSCOMPILING) and "TRUE" or "FALSE")
  local _is_apple = (_sysname == "Darwin")
  local _is_win = (_sysname == "Windows" or _sysname == "CYGWIN" or _sysname == "MSYS")
  local _is_unix = not (_sysname == "Windows" or _sysname == "DOS" or _sysname == "OS2")
  _scope_set(root, "CMAKE_HOST_UNIX", (root["CMAKE_HOST_SYSTEM_NAME"] ~= "Windows" and root["CMAKE_HOST_SYSTEM_NAME"] ~= "MSYS" and root["CMAKE_HOST_SYSTEM_NAME"] ~= "CYGWIN") and "1" or "0")
  _scope_set(root, "CMAKE_HOST_WIN32", (root["CMAKE_HOST_SYSTEM_NAME"] == "Windows" or root["CMAKE_HOST_SYSTEM_NAME"] == "CYGWIN" or root["CMAKE_HOST_SYSTEM_NAME"] == "MSYS") and "1" or "0")
  _scope_set(root, "UNIX", _is_unix and "TRUE" or "FALSE")
  _scope_set(root, "APPLE", _is_apple and "TRUE" or "FALSE")
  _scope_set(root, "WIN32", _is_win and "TRUE" or "FALSE")
  _scope_set(root, "CYGWIN", (_sysname == "CYGWIN") and "TRUE" or "FALSE")
  _scope_set(root, "MSYS", (_sysname == "MSYS") and "TRUE" or "FALSE")
  _scope_set(root, "MINGW", (_sysname == "Windows" and tc.TARGET_MACROS and tc.TARGET_MACROS:find("__MINGW", 1, true) ~= nil) and "TRUE" or "FALSE")
  _scope_set(root, "MSVC", "FALSE")
  do
    local _dep_ok = function(id)
      return (id == "GNU" or id == "Clang" or id == "AppleClang") and _sysname == "Linux"
    end
    for _, _l in ipairs({"C", "CXX"}) do
      local _ok = _dep_ok(root["CMAKE_" .. _l .. "_COMPILER_ID"])
      _scope_set(root, "CMAKE_" .. _l .. "_LINKER_DEPFILE_SUPPORTED", _ok and "TRUE" or "FALSE")
      _scope_set(root, "CMAKE_" .. _l .. "_LINK_DEPENDS_USE_LINKER", _ok and "TRUE" or "FALSE")
      _scope_set(root, "CMAKE_" .. _l .. "_LINKER_DEPFILE_FORMAT", "gcc")
      _scope_set(root, "CMAKE_" .. _l .. "_LINKER_DEPFILE_FLAGS", "LINKER:--dependency-file=<DEP_FILE>")
    end
  end
  _scope_set(root, "HAIKU", (_sysname == "Haiku") and "TRUE" or "FALSE")
  _scope_set(root, "ANDROID", (_sysname == "Android") and "TRUE" or "FALSE")
  _scope_set(root, "QNX", (_sysname == "QNX") and "TRUE" or "FALSE")
  _scope_set(root, "PROJECT_IS_TOP_LEVEL", "TRUE")
  _scope_set(root, "PROJECT_SOURCE_DIR", root["PROJECT_SOURCE_DIR"] or CFAKE_SRCDIR)
  _scope_set(root, "PROJECT_BINARY_DIR", root["PROJECT_BINARY_DIR"] or CFAKE_BUILDDIR)
  _scope_set(root, "CMAKE_COMPILER_IS_GNUCXX", (root["CMAKE_CXX_COMPILER_ID"] == "GNU" or root["CMAKE_CXX_COMPILER_ID"] == "Clang" or root["CMAKE_CXX_COMPILER_SIMULATE_ID"] == "GNU") and "1" or "")
  _scope_set(root, "CMAKE_COMPILER_IS_GNUCC", (root["CMAKE_C_COMPILER_ID"] == "GNU" or root["CMAKE_C_COMPILER_ID"] == "Clang" or root["CMAKE_C_COMPILER_SIMULATE_ID"] == "GNU") and "1" or "")
  _scope_set(root, "CMAKE_C_COMPILER_FRONTEND_VARIANT", (root["CMAKE_C_COMPILER_ID"] == "Clang" or root["CMAKE_C_COMPILER_ID"] == "AppleClang") and "Clang" or "GNU")
  _scope_set(root, "CMAKE_FILES_DIRECTORY", "/CMakeFiles")
  _scope_set(root, "CMAKE_C_OUTPUT_EXTENSION", ".o")
  _scope_set(root, "CMAKE_CXX_OUTPUT_EXTENSION", ".o")
  _scope_set(root, "CMAKE_ASM_OUTPUT_EXTENSION", ".o")
  _scope_set(root, "CMAKE_C_COMPILE_OBJECT", "<CMAKE_C_COMPILER> <DEFINES> <INCLUDES> <FLAGS> -o <OBJECT> -c <SOURCE>")
  _scope_set(root, "CMAKE_CXX_COMPILE_OBJECT", "<CMAKE_CXX_COMPILER> <DEFINES> <INCLUDES> <FLAGS> -o <OBJECT> -c <SOURCE>")
  _scope_set(root, "CMAKE_ASM_COMPILE_OBJECT", "<CMAKE_ASM_COMPILER> <DEFINES> <INCLUDES> <FLAGS> -o <OBJECT> -c <SOURCE>")
  _scope_set(root, "CMAKE_C_LINK_EXECUTABLE", "<CMAKE_C_COMPILER> <FLAGS> <CMAKE_C_LINK_FLAGS> <LINK_FLAGS> <OBJECTS> -o <TARGET> <LINK_LIBRARIES>")
  _scope_set(root, "CMAKE_CXX_LINK_EXECUTABLE", "<CMAKE_CXX_COMPILER> <FLAGS> <CMAKE_CXX_LINK_FLAGS> <LINK_FLAGS> <OBJECTS> -o <TARGET> <LINK_LIBRARIES>")
  _scope_set(root, "CMAKE_C_CREATE_SHARED_LIBRARY", "<CMAKE_C_COMPILER> <CMAKE_SHARED_LIBRARY_C_FLAGS> <LANGUAGE_COMPILE_FLAGS> <LINK_FLAGS> <CMAKE_SHARED_LIBRARY_CREATE_C_FLAGS> <SONAME_FLAG><TARGET_SONAME> -o <TARGET> <OBJECTS> <LINK_LIBRARIES>")
  _scope_set(root, "CMAKE_CXX_CREATE_SHARED_LIBRARY", "<CMAKE_CXX_COMPILER> <CMAKE_SHARED_LIBRARY_CXX_FLAGS> <LANGUAGE_COMPILE_FLAGS> <LINK_FLAGS> <CMAKE_SHARED_LIBRARY_CREATE_CXX_FLAGS> <SONAME_FLAG><TARGET_SONAME> -o <TARGET> <OBJECTS> <LINK_LIBRARIES>")
  _scope_set(root, "CMAKE_C_CREATE_STATIC_LIBRARY", "<CMAKE_AR> qc <TARGET> <LINK_FLAGS> <OBJECTS>")
  _scope_set(root, "CMAKE_CXX_CREATE_STATIC_LIBRARY", "<CMAKE_AR> qc <TARGET> <LINK_FLAGS> <OBJECTS>")
  _scope_set(root, "CMAKE_C_ARCHIVE_CREATE", "<CMAKE_AR> qc <TARGET> <LINK_FLAGS> <OBJECTS>")
  _scope_set(root, "CMAKE_CXX_ARCHIVE_CREATE", "<CMAKE_AR> qc <TARGET> <LINK_FLAGS> <OBJECTS>")
  _scope_set(root, "CMAKE_C_ARCHIVE_APPEND", "<CMAKE_AR> q <TARGET> <LINK_FLAGS> <OBJECTS>")
  _scope_set(root, "CMAKE_CXX_ARCHIVE_APPEND", "<CMAKE_AR> q <TARGET> <LINK_FLAGS> <OBJECTS>")
  _scope_set(root, "CMAKE_C_ARCHIVE_FINISH", "<CMAKE_RANLIB> <TARGET>")
  _scope_set(root, "CMAKE_CXX_ARCHIVE_FINISH", "<CMAKE_RANLIB> <TARGET>")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_PREFIX", "lib")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_SUFFIX", ".so")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_C_FLAGS", "-fPIC")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_CXX_FLAGS", "-fPIC")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_CREATE_C_FLAGS", "-shared")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_CREATE_CXX_FLAGS", "-shared")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_RUNTIME_C_FLAG", "-Wl,-rpath,")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_RUNTIME_CXX_FLAG", "-Wl,-rpath,")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_RUNTIME_C_FLAG_SEP", ":")
  _scope_set(root, "CMAKE_SHARED_LIBRARY_RUNTIME_CXX_FLAG_SEP", ":")
  _scope_set(root, "CMAKE_MODULE_LIBRARY_PREFIX", "lib")
  _scope_set(root, "CMAKE_MODULE_LIBRARY_SUFFIX", ".so")
  _scope_set(root, "CMAKE_C_COMPILER_ID", cache_vars["CMAKE_C_COMPILER_ID"] or tc.CMAKE_C_COMPILER_ID or root["CMAKE_C_COMPILER_ID"] or "Unknown")
  _scope_set(root, "CMAKE_CXX_COMPILER_ID", cache_vars["CMAKE_CXX_COMPILER_ID"] or tc.CMAKE_CXX_COMPILER_ID or root["CMAKE_CXX_COMPILER_ID"] or "Unknown")
  _scope_set(root, "CMAKE_STATIC_LIBRARY_PREFIX", "lib")
  _scope_set(root, "CMAKE_STATIC_LIBRARY_SUFFIX", ".a")
  _scope_set(root, "CMAKE_FIND_LIBRARY_PREFIXES", "lib")
  _scope_set(root, "CMAKE_FIND_LIBRARY_SUFFIXES", ".so;.a")
  _scope_set(root, "CMAKE_CFG_INTDIR", ".")
  _scope_set(root, "CMAKE_GENERATOR", "Unix Makefiles")
  _scope_set(root, "CMAKE_EXECUTABLE_SUFFIX", "")
  _scope_set(root, "CMAKE_CXX_OUTPUT_EXTENSION", ".o")
  _scope_set(root, "CMAKE_C_IMPLICIT_LINK_LIBRARIES", "")
  _scope_set(root, "CMAKE_CXX_IMPLICIT_LINK_LIBRARIES", "")
  _scope_set(root, "CMAKE_PLATFORM_IMPLICIT_LINK_DIRECTORIES", cache_vars["CMAKE_PLATFORM_IMPLICIT_LINK_DIRECTORIES"] or "/lib;/lib32;/lib64;/usr/lib;/usr/lib32;/usr/lib64")
  _scope_set(root, "CMAKE_C_IMPLICIT_LINK_DIRECTORIES", cache_vars["CMAKE_C_IMPLICIT_LINK_DIRECTORIES"] or S._probe_implicit_link_dirs(tc.CC or "cc", false))
  _scope_set(root, "CMAKE_CXX_IMPLICIT_LINK_DIRECTORIES", cache_vars["CMAKE_CXX_IMPLICIT_LINK_DIRECTORIES"] or S._probe_implicit_link_dirs(tc.CXX or "c++", true))
  _scope_set(root, "CMAKE_C_IMPLICIT_LINK_FRAMEWORK_DIRECTORIES", "")
  _scope_set(root, "CMAKE_CXX_IMPLICIT_LINK_FRAMEWORK_DIRECTORIES", "")
  _scope_set(root, "CMAKE_SIZEOF_VOID_P", (tc.TARGET_PROCESSOR and tc.TARGET_PROCESSOR:match("64$")) and "8" or ((tc.TARGET_PROCESSOR == "x86_64" or tc.TARGET_PROCESSOR == "aarch64") and "8" or "4"))
  if tc.TARGET_PROCESSOR == "unknown" then _scope_set(root, "CMAKE_SIZEOF_VOID_P", "8") end
  _scope_set(root, "CMAKE_CXX_COMPILER_FRONTEND_VARIANT", (root["CMAKE_CXX_COMPILER_ID"] == "Clang" or root["CMAKE_CXX_COMPILER_ID"] == "AppleClang") and "Clang" or "GNU")
  -- per-config flag variables carry upstream defaults for script visibility.
  -- Emit injects the upstream default only for the active build type, and
  -- only when no one set the variable. The user -O and -g tokens in
  -- CFLAGS/CXXFLAGS stay in config.mak and come last at emit time, so
  -- they override the default -O. -DNDEBUG must reach the compile line
  -- for Release-like types: without it, ASSERT_DISABLED stays 0 and
  -- code inside #if !ASSERT_DISABLED fails to parse (WebKit Timer.cpp
  -- Optional under TESTBUILD=1 with -DCMAKE_BUILD_TYPE=Release).
  S._cfg_defaults = {}
  local _cfg_def = {DEBUG="-g", RELEASE="-O3 -DNDEBUG", RELWITHDEBINFO="-O2 -g -DNDEBUG", MINSIZEREL="-Os -DNDEBUG"}
  if not truthy(cache_vars["CMAKE_NOT_USING_CONFIG_FLAGS"]) then
    for _, lang in ipairs({"C", "CXX", "ASM"}) do
      for _, cfg in ipairs({"DEBUG", "RELEASE", "RELWITHDEBINFO", "MINSIZEREL"}) do
        local _k = "CMAKE_" .. lang .. "_FLAGS_" .. cfg
        -- _scope_set, not root[]: reads go through __cfake_hist, so a
        -- raw table write stays invisible (CMAKE_C_FLAGS_RELEASE read
        -- back empty and -DNDEBUG never reached the compile line).
        if cache_vars[_k] == nil then cache_vars[_k] = _cfg_def[cfg] or "" end
        _scope_set(root, _k, cache_vars[_k])
        S._cfg_defaults[_k] = _cfg_def[cfg] or ""
      end
    end
  end
  _scope_set(root, "CMAKE_EXPORT_COMPILE_COMMANDS", cache_vars["CMAKE_EXPORT_COMPILE_COMMANDS"] or "OFF")
  -- builtin knobs for --list-vars (kind=builtin; user -D wins via cache_vars)
  cache_note("CMAKE_INSTALL_PREFIX", "PATH", "Install prefix (default /usr/local; empty = sabotage-style)", "builtin")
  cache_note("CMAKE_BUILD_TYPE", "STRING", "Default Custom when CFLAGS/CXXFLAGS/LDFLAGS are set, otherwise empty like CMake", "builtin", nil,
    {"Custom", "Debug", "Release", "MinSizeRel", "RelWithDebInfo"})
  cache_note("BUILD_SHARED_LIBS", "BOOL", "Build shared libraries when a project asks", "builtin")
  cache_note("CMAKE_SYSTEM_NAME", "STRING", "Target OS (derived from CC macros; -D overrides)", "builtin")
  cache_note("CMAKE_SYSTEM_PROCESSOR", "STRING", "Target CPU (derived from CC macros; -D overrides)", "builtin")
  cache_note("CMAKE_VERBOSE_MAKEFILE", "BOOL", "Echo full compile lines by default (make V=1)", "builtin")
  cache_note("BUILD_TESTING", "BOOL", "Enable tests (enable_testing)", "builtin")
  cache_note("CFAKE_ALLOW_NETWORK", "BOOL", "Allow network downloads in file(DOWNLOAD) and add_custom_command -P scripts (default OFF)", "builtin")
  cache_note("CFAKE_FIND_BASIC", "BOOL", "Fast package search: try pkg-config and compiler link probes before Find<Pkg> modules/config files; fall back to package files when probes fail (default OFF)", "builtin")
  dir_stack[#dir_stack+1] = {src = CFAKE_SRCDIR, bin = CFAKE_BUILDDIR, defines = {}, includes = {}, link_libs = {}}
end
S.init_state = init_state

-- Compiler identity detection.
-- Upstream identifies the compiler by predefined macros. We do the same
-- with a tiny -dM probe per language, so wrappers and flag prefixes in
-- CC/CXX (ccache, gcc -m32) report the real compiler, not the wrapper.
-- Override path for bespoke compilers (cproc, 8cc, ...):
--   -DCMAKE_<LANG>_COMPILER_ID=<Mine> -DCMAKE_<LANG>_COMPILER_SIMULATE_ID=GNU
-- The SIMULATE_ID declares the compatibility surface scripts branch on.
-- Detection never guesses GNU for an unknown compiler: it reports
-- "Unknown" and leaves version empty unless a probe proves otherwise.
-- One invocation per language in the common case: the -dM dump carries
-- both ID macros and version macros. Fallbacks run only when the dump
-- yields no version (unknown or minimal compilers).
local function _compiler_id_and_version(progword, is_cxx)
  if not progword or progword == "" then return "Unknown", "" end
  -- -dM dump through execute_process: full compiler text, no shell quoting surprises.
  local _w = split_words(progword)
  _w[#_w+1] = "-dM"; _w[#_w+1] = "-E"; _w[#_w+1] = "-x"; _w[#_w+1] = is_cxx and "c++" or "c"; _w[#_w+1] = "-"
  local dump, _rc = repl.execute(_w)
  local id, ver = "Unknown", ""
  local _defstd = nil
  if dump then
    if is_cxx then
      local _cp = tonumber(dump:match("__cplusplus (%d+)L") or dump:match("__cplusplus (%d+)"))
      if _cp then
        if _cp >= 202302 then _defstd = "23"
        elseif _cp >= 202002 then _defstd = "20"
        elseif _cp >= 201703 then _defstd = "17"
        elseif _cp >= 201402 then _defstd = "14"
        elseif _cp >= 201103 then _defstd = "11"
        else _defstd = "98" end
      elseif dump:find("__cplusplus") then
        _defstd = "98"
      end
    else
      local _cv = tonumber(dump:match("__STDC_VERSION__ (%d+)L") or dump:match("__STDC_VERSION__ (%d+)"))
      if _cv then
        if _cv >= 202311 then _defstd = "23"
        elseif _cv >= 201710 then _defstd = "17"
        elseif _cv >= 201112 then _defstd = "11"
        elseif _cv >= 199901 then _defstd = "99"
        else _defstd = "90" end
      elseif dump:find("__STDC_VERSION__") == nil then
        _defstd = "90"
      end
    end
    if dump:find("__clang__") then
      id = "Clang"
      ver = dump:match("__clang_version__ ([0-9%.]+)") or ""
      if dump:find("__APPLE__") then id = "AppleClang" end
    elseif dump:find("__GNUC__") then
      id = "GNU"
      ver = dump:match("__VERSION__ \"([^\"]+)\"") or ""
      ver = ver:match("([0-9]+%.[0-9]+%.?[0-9]*)") or ver
    elseif dump:find("_MSC_VER") then
      id = "MSVC"
      local _mv = dump:match("_MSC_VER ([0-9]+)")
      ver = _mv and tostring(math.floor(tonumber(_mv) / 100)) .. "." .. tostring(tonumber(_mv) % 100) or ""
    elseif dump:find("__INTEL_COMPILER") then
      id = "Intel"
    elseif dump:find("__NVCC__") then
      id = "NVCC"
    end
  end
  if ver == "" then
    local _w2 = split_words(progword); _w2[#_w2+1] = "-dumpfullversion"; _w2[#_w2+1] = "-dumpversion"
    local o2 = repl.execute(_w2)
    if o2 then ver = tostring(o2):match("^%s*([0-9][0-9%.]*)") or "" end
  end
  if ver == "" then
    local _w3 = split_words(progword); _w3[#_w3+1] = "--version"
    local o3 = repl.execute(_w3)
    if o3 then ver = tostring(o3):match("([0-9]+%.[0-9]+%.?[0-9]*)") or "" end
  end
  if _defstd then
    S._default_std = S._default_std or {}
    S._default_std[is_cxx and "CXX" or "C"] = tonumber(_defstd)
  end
  return id, ver
end

-- Probe the compiler driver for its implicit -L directories.  Real CMake
-- parses the linker command line (the -L options passed by the driver),
-- which excludes the platform implicit directories (/lib, /usr/lib, ...).
S._implicit_link_cache = {}
S._probe_implicit_link_dirs = function(progword, is_cxx)
  local _implicit_link_cache = S._implicit_link_cache
  local ck = tostring(progword or "") .. (is_cxx and "\1cxx" or "\1c")
  if _implicit_link_cache[ck] ~= nil then return _implicit_link_cache[ck] end
  if not progword or progword == "" then _implicit_link_cache[ck] = ""; return "" end
  local words = split_words(progword)
  local function run(extra)
    local w = {}
    for _, x in ipairs(words) do w[#w+1] = x end
    for _, x in ipairs(extra) do w[#w+1] = x end
    local out, _, err = repl.execute(w)
    return tostring(out or "") .. "\n" .. tostring(err or "")
  end
  local dirs, seen = {}, {}
  local function add_dir(d)
    if not d or d == "" then return end
    d = S._cm_collapse_abs(d)
    d = d:gsub("/+$", "")
    if d == "" then d = "/" end
    if not seen[d] then seen[d] = true; dirs[#dirs+1] = d end
  end
  local text = run({"-###", "-x", is_cxx and "c++" or "c", "/dev/null", "-o", "/dev/null"})
  local found = false
  for tok in text:gmatch("%S+") do
    local d = tok:match("^%-L(.+)$")
    if d and d ~= "" then add_dir(d); found = true end
  end
  if not found then
    local text2 = run({"-print-search-dirs"})
    local libs = text2:match("libraries: =(.*)")
    if libs then
      for d in libs:gmatch("[^:]+") do add_dir(d) end
    end
  end
  local res = table.concat(dirs, ";")
  _implicit_link_cache[ck] = res
  return res
end

-- ============ main entry called from C via dofile return? C calls repl_main(src,bin,defines,tc) ============
function repl_main(srcdir, builddir, tc)
  srcdir = S._norm_abs(srcdir); builddir = S._norm_abs(builddir)
  CFAKE_SRCDIR = srcdir; CFAKE_BUILDDIR = builddir
  S.tc = tc or {}
  -- Compiler identity: probe macros per language. User -D wins.
  -- Bespoke compilers: -DCMAKE_<LANG>_COMPILER_ID=CPROC
  --   -DCMAKE_<LANG>_COMPILER_SIMULATE_ID=GNU
  -- declares the GNU compatibility surface without faking detection.
  do
    local _cid, _cver = _compiler_id_and_version(tc.CC, false)
    local _xid, _xver = _compiler_id_and_version(tc.CXX, true)
    S.tc.CMAKE_C_COMPILER_ID = cache_vars["CMAKE_C_COMPILER_ID"] or _cid
    S.tc.CMAKE_CXX_COMPILER_ID = cache_vars["CMAKE_CXX_COMPILER_ID"] or _xid
    S.tc.CMAKE_C_COMPILER_SIMULATE_ID = cache_vars["CMAKE_C_COMPILER_SIMULATE_ID"] or ((_cid ~= S.tc.CMAKE_C_COMPILER_ID) and "" or "")
    S.tc.CMAKE_CXX_COMPILER_SIMULATE_ID = cache_vars["CMAKE_CXX_COMPILER_SIMULATE_ID"] or ""
    S.tc.CMAKE_C_COMPILER_VERSION = cache_vars["CMAKE_C_COMPILER_VERSION"] or _cver
    S.tc.CMAKE_CXX_COMPILER_VERSION = cache_vars["CMAKE_CXX_COMPILER_VERSION"] or _xver
  end

  init_state(S.tc, CFAKE_DEFINES)
  -- GNUInstallDirs values are filled by our module; preset FULL_ defaults so scripts that skip include() still work
  local prefix = get_var("CMAKE_INSTALL_PREFIX") or ""
  local function setdir(name, rel)
    if get_var("CMAKE_INSTALL_" .. name) == nil then
      -- Real GNUInstallDirs moves the standard hierarchy under usr/ when
      -- the prefix is /; etc, var and var/run stay at the root.
      if prefix == "/" and not (name == "SYSCONFDIR" or name == "LOCALSTATEDIR" or name == "RUNSTATEDIR") then
        rel = "usr/" .. rel
      end
      set_var("CMAKE_INSTALL_" .. name, rel)
      set_var("CMAKE_INSTALL_FULL_" .. name, (prefix == "/" and ("/" .. rel)) or (prefix .. "/" .. rel))
    end
  end
  setdir("BINDIR", "bin"); setdir("SBINDIR", "sbin"); setdir("LIBEXECDIR", "libexec")
  setdir("INCLUDEDIR", "include"); setdir("LIBDIR", "lib"); setdir("MANDIR", "share/man")
  setdir("DOCDIR", "share/doc"); setdir("SYSCONFDIR", get_var("CMAKE_INSTALL_SYSCONFDIR") or "etc")
  setdir("DATAROOTDIR", "share"); setdir("DATADIR", "share"); setdir("LOCALSTATEDIR", "var")
  setdir("RUNSTATEDIR", "var/run"); setdir("SHAREDSTATEDIR", "com"); setdir("LOCALEDIR", "share/locale")
  if get_var("CMAKE_INSTALL_FULL_SYSCONFDIR") == nil then set_var("CMAKE_INSTALL_FULL_SYSCONFDIR", (prefix == "/" and ("/etc")) or (prefix .. "/etc")) end
  if get_var("CMAKE_INSTALL_FULL_LOCALSTATEDIR") == nil then set_var("CMAKE_INSTALL_FULL_LOCALSTATEDIR", (prefix == "/" and ("/var")) or (prefix .. "/var")) end
  if get_var("CMAKE_INSTALL_FULL_RUNSTATEDIR") == nil then set_var("CMAKE_INSTALL_FULL_RUNSTATEDIR", (prefix == "/" and ("/var/run")) or (prefix .. "/var/run")) end
  if get_var("CMAKE_INSTALL_FULL_DATAROOTDIR") == nil then set_var("CMAKE_INSTALL_FULL_DATAROOTDIR", (prefix == "/" and ("/usr/share")) or (prefix .. "/share")) end
  if get_var("CMAKE_INSTALL_FULL_DATADIR") == nil then set_var("CMAKE_INSTALL_FULL_DATADIR", (prefix == "/" and ("/usr/share")) or (prefix .. "/share")) end
  if get_var("CMAKE_INSTALL_FULL_SHAREDSTATEDIR") == nil then set_var("CMAKE_INSTALL_FULL_SHAREDSTATEDIR", (prefix == "/" and ("/usr/com")) or (prefix .. "/com")) end
  if get_var("CMAKE_INSTALL_FULL_OLDINCLUDEDIR") == nil then set_var("CMAKE_INSTALL_FULL_OLDINCLUDEDIR", "/usr/include") end
  -- module path defaults
  local mp = get_var("CMAKE_MODULE_PATH") or ""
  set_var("CMAKE_MODULE_PATH", mp)
  local listfile = CFAKE_SRCDIR .. "/CMakeLists.txt"
  local nodes = parse_file(listfile)
  prof("parsed")
  local ok, res = _ts_exec_file(nodes, listfile)
  prof("body-done")
  if not ok then
    if tostring(res):find("__RETURN__", 1, true) then ok = true
    else error(res) end
  end
  if ok then
    local _topdir = dir_stack[#dir_stack]
    run_deferred_calls_for_dir(_topdir)
  end
  prof("top-drain-done")
  if S.send_error then error("cfake: SEND_ERROR occurred") end
  -- cfake build-type default: if neither -D nor the project chose a type,
  -- Custom is used when environment build flags are present (optimization
  -- comes from CFLAGS/CXXFLAGS/LDFLAGS; Custom adds no per-config flags).
  -- With no environment build flags, leave the value empty like CMake.
  do
    local _btv = get_var("CMAKE_BUILD_TYPE")
    if _btv == nil or tostring(_btv) == "" then
      local _has_env_build_flags = (S.tc.CFLAGS ~= nil and S.tc.CFLAGS ~= "")
        or (S.tc.CXXFLAGS ~= nil and S.tc.CXXFLAGS ~= "")
        or (S.tc.LDFLAGS ~= nil and S.tc.LDFLAGS ~= "")
      if _has_env_build_flags then
        cache_vars["CMAKE_BUILD_TYPE"] = "Custom"
        _scope_set(scopes[1], "CMAKE_BUILD_TYPE", "Custom")
      end
    end
  end
  do local _mt0 = _ep2_on and _now() or 0; _materialize_all(); if _ep2_on then S._mat_t = _now() - _mt0 end end
  if os.getenv("CFAKE_PROFILE") and S._probe_stats then io.stderr:write("PROFILE probes sync=" .. S._probe_stats.sync .. " async=" .. (S._probe_stats.async or 0) .. " memo=" .. (S._probe_stats.memo or 0) .. " pkg_sync=" .. (S._probe_stats.pkg_sync or 0) .. " files=" .. S._prof_counts.files_parsed .. " nodes=" .. S._prof_counts.nodes .. " globs=" .. S._prof_counts.globs .. " reads=" .. S._prof_counts.reads .. " execs=" .. S._prof_counts.execs .. "\n") end
  if os.getenv("CFAKE_PROFILE") then io.stderr:write("PROFILE counts cmds=" .. S._prof_counts.cmds .. " cmds_t=" .. string.format("%.2f", S._prof_counts.cmds_t) .. " popens=" .. S._prof_counts.popens .. " waits=" .. S._prof_counts.waits .. " wait_t=" .. string.format("%.2f", S._prof_counts.wait_t) .. " gc_t=" .. string.format("%.2f", S._prof_counts.gc_t) .. "\n") end
  _prof_dump()
  if os.getenv("CFAKE_PROFILE") then io.stderr:write("PROFILE deepcopy calls=" .. S._prof_counts.dc_calls .. " entries=" .. S._prof_counts.dc_entries .. "\n") end
  prof("eval-done")
  -- expose results to C emitter via globals
  _G.CFAKE_RESULT = {
    targets = targets, target_order = target_order, alias_map = alias_map,
    installs = installs, customs = customs, tests = tests_list,
    cache = cache_vars, cache_meta = cache_meta, cache_order = cache_order, scope = scopes[1], projects = projects,
    project_name = S.project_name, languages = S.languages,
    gen_headers = gen_headers, subdirs = subdirs,
    testing_enabled = S.testing_enabled, source_props = S.source_props,
    exports = S.exports, build_exports = S.build_exports,
    tc = S.tc,
    get_var = get_var,
  }
  return 0
end

-- cmake -P script mode: evaluate one script file, write no build files.
function repl_script(scriptfile, workdir, tc)
  CFAKE_SRCDIR = workdir; CFAKE_BUILDDIR = workdir
  S.tc = tc or {}
  do
    local _cid, _cver = _compiler_id_and_version(tc and tc.CC, false)
    local _xid, _xver = _compiler_id_and_version(tc and tc.CXX, true)
    S.tc.CMAKE_C_COMPILER_ID = cache_vars["CMAKE_C_COMPILER_ID"] or _cid
    S.tc.CMAKE_CXX_COMPILER_ID = cache_vars["CMAKE_CXX_COMPILER_ID"] or _xid
    S.tc.CMAKE_C_COMPILER_SIMULATE_ID = cache_vars["CMAKE_C_COMPILER_SIMULATE_ID"] or ""
    S.tc.CMAKE_CXX_COMPILER_SIMULATE_ID = cache_vars["CMAKE_CXX_COMPILER_SIMULATE_ID"] or ""
    S.tc.CMAKE_C_COMPILER_VERSION = cache_vars["CMAKE_C_COMPILER_VERSION"] or _cver
    S.tc.CMAKE_CXX_COMPILER_VERSION = cache_vars["CMAKE_CXX_COMPILER_VERSION"] or _xver
  end
  init_state(S.tc, CFAKE_DEFINES)
  -- -P scripts run from the generated Makefile. The knob arrives either
  -- as -DCFAKE_ALLOW_NETWORK=... at configure time (persisted in
  -- config.mak, exported by make) or through the environment at make time.
  do
    local _dl = cache_vars["CFAKE_ALLOW_NETWORK"]
    if _dl == nil then _dl = os.getenv("CFAKE_ALLOW_NETWORK") end
    if _dl ~= nil and _dl ~= "" then cache_vars["CFAKE_ALLOW_NETWORK"] = tostring(_dl); _scope_set(cur_scope(), "CFAKE_ALLOW_NETWORK", tostring(_dl)) end
  end
  _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_FILE", scriptfile)
  _scope_set(cur_scope(), "CMAKE_CURRENT_LIST_DIR", dirname(scriptfile))
  _scope_set(scopes[1], "CMAKE_CURRENT_LIST_FILE", scriptfile)
  _scope_set(scopes[1], "CMAKE_CURRENT_LIST_DIR", dirname(scriptfile))
  set_var("CMAKE_SCRIPT_MODE_FILE", scriptfile)
  set_var("CMAKE_EXECUTABLE_SUFFIX", "")
  local nodes = parse_file(scriptfile)
  local ok, res = _ts_exec_file(nodes, scriptfile)
  if not ok then
    if tostring(res):find("__RETURN__", 1, true) then ok = true
    else error(res) end
  end
  if S.send_error then error("cfake: SEND_ERROR occurred") end
  return 0
end

-- C driver calls: dofile then repl_main(CFAKE_SRCDIR, CFAKE_BUILDDIR, repl.toolchain())

-- ================= emitter (config.mak + Makefile) =================
-- Q4 elaborated (HOST_TOOLS): per-target opt-in property.
--   set_target_properties(gen PROPERTIES HOST_TOOLS ON)
--   (also accepted spellings: HOST_COMPILER ON, SOURCE_DIR host)
-- Effect: that target compiles and links with HOSTCC/HOSTCXX and plain
-- `ar`/`ranlib` of the build machine, objects under CMakeFiles/<t>.host.dir/.
-- Cross builds: other targets keep CC/CROSS_COMPILE tools. Native builds:
-- HOST_TOOLS is a no-op (HOSTCC defaults to CC). No second configure run is
-- needed (unlike the llvm601 HOST/ pattern). A host target may only link
-- host targets / plain host libs; linking a target binary into it is an error
-- at emit time. add_custom_command(COMMAND $<TARGET_FILE:gen>) then works
-- under cross because gen is the host binary path.
-- Q6 (install EXPORT): install(EXPORT <set> DESTINATION <dir>) writes
-- <dir>/<set>.cmake with plain add_library IMPORTED lines and
-- name-based INTERFACE flags. No absolute paths are baked in, so
-- DESTDIR and cross builds keep working. Consumers include the file
-- through their own <Pkg>Config.cmake in config mode.
local fees = {}
local fees = {}
function shell_quote(s)
  s = tostring(s)
  if s == "" then return "''" end
  if s:find("^[%w_@%+%=:,./%-]+$") then return s end
  -- Single quotes need no escaping: a word carrying a double quote
  -- (-combiners="Foo") must reach the tool with the quotes stripped.
  if not s:find("'", 1, true) and not s:find("[\n\r\t]") then return "'" .. s .. "'" end
  if s:find('^[%w_@%+%=:,./%-"]+$') and s:find('"', 1, true) and (select(2, s:gsub('"', '"')) % 2 == 0) then return '"' .. s:gsub('"', '\\"') .. '"' end
  if not s:find("[\n\r\t]") then return "'" .. s:gsub("'", "'\\''") .. "'" end
  local parts = {}; local i = 1; local cur = ""
  local function _flush() if cur ~= "" then parts[#parts+1] = "'" .. cur:gsub("'", "'\\''") .. "'" end; cur = "" end
  while i <= #s do
    local c = s:sub(i, i)
    if c == "\n" then _flush(); parts[#parts+1] = "$'\\n'"; i = i + 1
    elseif c == "\r" then _flush(); parts[#parts+1] = "$'\\r'"; i = i + 1
    elseif c == "\t" then _flush(); parts[#parts+1] = "$'\\t'"; i = i + 1
    else cur = cur .. c; i = i + 1 end
  end
  _flush()
  if #parts == 0 then return "''" end
  return table.concat(parts, "")
end
-- Multi-word tool commands ("ccache gcc", "gcc -m32") split into
-- words; single-word paths quote normally.
S.shell_quote_cmd = function(s)
  s = tostring(s)
  if s:find("[ \t]") then
    local _parts = {}
    for _w in s:gmatch("%S+") do _parts[#_parts+1] = shell_quote(_w) end
    return table.concat(_parts, " ")
  end
  return shell_quote(s)
end
local function shell_quote_recipe(s)
  s = tostring(s)
  -- Make variables $(<target>_OUT...) pass through unquoted so
  -- make expands them. Everything else is shell-quoted, then
  -- remaining $ signs are doubled for make.
  local m = s:match("^%$%(([%w_-]+_OUT[%w_]*)%)$")
  if m then return "$(" .. m .. ")" end
  -- Custom-command argv is emitted the way cmake emits it: a word of
  -- safe characters with balanced double quotes keeps the quotes, and
  -- the shell strips them at run time. Escaping them instead hands the
  -- tool a literal \" (llvm-tblgen could not find its combiner name).
  -- Define flags never come here; they need the escaped form.
  if s:sub(1, 2) ~= "-D" and s:sub(1, 2) ~= "-U"
     and s:find('"', 1, true) and not s:find("[\\%$`' \t\n\r]")
     and (select(2, s:gsub('"', '"')) % 2 == 0)
     and s:find('^[%w_@%+%=:,./%-"]+$') then
    return s
  end
  if s:sub(1, 1) == "\003" then
    local rest = s:sub(2)
    local m2 = rest:match("^%$%(([%w_-]+_OUT[%w_]*)%)$")
    if m2 then return "$(" .. m2 .. ")" end
    return shell_quote(rest):gsub("%$", "$$")
  end
  local q = shell_quote(s)
  return q:gsub("%$", "$$")
end
local function norm_slash_dot(s)
  s = tostring(s)
  while #s > 1 and s:sub(-2) == "/." do s = s:sub(1, -3) end
  if s == "/." then return "/" end
  return s
end
local function make_escape(s)
  return tostring(s):gsub("%$", "$$")
end
S._rel_cache = S._rel_cache or {}
S._rel_join = function(base, tail)
  if base == "." or base == "" then return tail end
  if tail == nil or tail == "" then return base end
  return base .. "/" .. tail
end
S._lex_parts = function(p)
  local parts = {}
  for c in tostring(p):gmatch("[^/]+") do
    if c == ".." then if #parts > 0 then parts[#parts] = nil end
    elseif c ~= "." then parts[#parts+1] = c end
  end
  return parts
end
S._norm_abs = function(p)
  local s = tostring(p or "")
  if s == "" then return s end
  local abs = s:sub(1, 1) == "/"
  return (abs and "/" or "") .. table.concat(S._lex_parts(s), "/")
end
S._cm_collapse_abs = function(p)
  local s = tostring(p or "")
  if s == "" then return s end
  local dbl = s:sub(1, 2) == "//" and s:sub(1, 3) ~= "///"
  local abs = s:sub(1, 1) == "/"
  local body = s
  if dbl then body = s:sub(3) elseif abs then body = s:sub(2) end
  local parts = {}
  for c in body:gmatch("[^/]+") do
    if c == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then parts[#parts] = nil end
    elseif c ~= "." then
      parts[#parts + 1] = c
    end
  end
  local out = table.concat(parts, "/")
  if dbl then return "//" .. out
  elseif abs then return "/" .. out
  else return out end
end
S._rewrite_abs_paths = function(s, builddir, srcdir)
  local roots = {}
  if builddir and builddir ~= "" then roots[#roots+1] = {root=builddir, rel="."} end
  if srcdir and srcdir ~= "" and srcdir ~= builddir then
    roots[#roots+1] = {root=srcdir, rel=S._rel_between(builddir, srcdir)}
  end
  table.sort(roots, function(a, b) return #a.root > #b.root end)
  local out = tostring(s)
  for _, r in ipairs(roots) do
    local repl = "$(CURDIR)"
    if r.rel ~= "." and r.rel ~= "" then repl = repl .. "/" .. r.rel end
    local res = {}
    local i = 1
    while true do
      local a, b = out:find(r.root, i, true)
      if not a then res[#res+1] = out:sub(i); break end
      local prev = a > 1 and out:sub(a-1, a-1) or ""
      local after = b < #out and out:sub(b+1, b+1) or ""
      local bad_prev = prev ~= "" and prev:match("[%w_./%-]") ~= nil
      local bad_after = after ~= "" and after:match("[%w_.%-]") ~= nil
      if not bad_prev and not bad_after then
        res[#res+1] = out:sub(i, a-1) .. repl
      else
        res[#res+1] = out:sub(i, b)
      end
      i = b + 1
    end
    out = table.concat(res)
  end
  return out
end
S._rel_between = function(from_abs, to_abs)
  local f = S._lex_parts(from_abs); local t = S._lex_parts(to_abs)
  local i = 1
  while i <= #f and i <= #t and f[i] == t[i] do i = i + 1 end
  local out = {}
  for j = i, #f do out[#out+1] = ".." end
  for j = i, #t do out[#out+1] = t[j] end
  if #out == 0 then return "." end
  return table.concat(out, "/")
end
local function rel_or_abs(builddir, path)
  path = tostring(path)
  local _ck = builddir .. "\0" .. path
  local _cv = S._rel_cache[_ck]
  if _cv ~= nil then return _cv end
  if path:sub(1, 1) ~= "/" then
    if not path:find("/../", 1, true) and not path:find("/./", 1, true) and path:sub(1, 3) ~= "../" and path:sub(-2) ~= "/." then
      S._rel_cache[_ck] = path
      return path
    end
    local _norm = table.concat(S._lex_parts(path), "/")
    if _norm == "" then _norm = "." end
    S._rel_cache[_ck] = _norm
    return _norm
  end
  local _norm = S._norm_abs(path)
  local _bd = S._norm_abs(builddir)
  local _sd = (CFAKE_SRCDIR and CFAKE_SRCDIR ~= "") and S._norm_abs(CFAKE_SRCDIR) or nil
  if _norm == _bd then _cv = "."
  elseif _norm:sub(1, #_bd + 1) == _bd .. "/" then _cv = _norm:sub(#_bd + 2)
  elseif _sd and (_norm == _sd or _norm:sub(1, #_sd + 1) == _sd .. "/") then
    _cv = S._rel_between(_bd, _norm)
  else
    _cv = _norm
  end
  S._rel_cache[_ck] = _cv
  return _cv
end
local function out_name_of(t)
  local _o = t.props.OUTPUT_NAME
  if _o == nil or _o == false or _o == "" then _o = t.name end
  if tostring(_o):find("$<", 1, true) then _o = expand_genex_in_string(tostring(_o), t.name) end
  return _o
end
local function host_of_target(t) return t and t.props and truthy(t.props.HOST_TOOLS) or (t and t.props and truthy(t.props.HOST_COMPILER)) or false end
local function target_filename(t)
  local outname = out_name_of(t)
  -- empty PREFIX means no prefix; absent means lib (handled below)
  local pfx = t.props.PREFIX
  local sfx = t.props.SUFFIX
  -- Oracle default PREFIX for libraries is "lib" unless the
  -- PREFIX property is explicitly set (empty string means no prefix,
  -- as intel-media-driver sets for its DRI module). Only a set
  -- property overrides the default; unset falls back to "lib".
  if t.type == "STATIC" then return (pfx ~= nil and pfx or "lib") .. outname .. (sfx or ".a") end
  if t.type == "SHARED" then
    local ver = t.props.VERSION
    return (pfx ~= nil and pfx or "lib") .. outname .. (sfx or (ver and (".so." .. ver) or ".so"))
  end
  if t.type == "MODULE" then return (pfx ~= nil and pfx or "lib") .. outname .. (sfx or ".so") end
  if t.type == "EXECUTABLE" then return outname end
  if t.type == "OBJECT" then return outname .. ".o" end
  return outname
end
-- Under policy CMP0026 OLD (still used by projects with old
-- cmake_minimum_required), the LOCATION property is the linkable file
-- path: for a versioned shared library CMake reports libfoo.so, not the
-- fully versioned libfoo.so.1.2.3.
target_filename_fwd = function(t)
  if t.type == "SHARED" then
    local outname = out_name_of(t)
    local pfx = t.props.PREFIX
    local sfx = t.props.SUFFIX
    return (pfx ~= nil and pfx or "lib") .. outname .. (sfx or ".so")
  end
  return target_filename(t)
end
S._target_out_dir_abs = function(t)
  local _d = nil
  local function _ov(name)
    if t._init_vars and t._init_vars[name] ~= nil then return t._init_vars[name] end
    return get_var(name)
  end
  if t.type == "EXECUTABLE" then
    _d = t.props.RUNTIME_OUTPUT_DIRECTORY or t.props.RUNTIME_OUTPUT_DIRECTORY_RELEASE or _ov("CMAKE_RUNTIME_OUTPUT_DIRECTORY")
  elseif t.type == "STATIC" then
    _d = t.props.ARCHIVE_OUTPUT_DIRECTORY or t.props.ARCHIVE_OUTPUT_DIRECTORY_RELEASE or _ov("CMAKE_ARCHIVE_OUTPUT_DIRECTORY")
    if _d == nil or _d == "" then _d = t.props.LIBRARY_OUTPUT_DIRECTORY or _ov("CMAKE_LIBRARY_OUTPUT_DIRECTORY") end
  elseif t.type == "SHARED" or t.type == "MODULE" then
    _d = t.props.LIBRARY_OUTPUT_DIRECTORY or t.props.LIBRARY_OUTPUT_DIRECTORY_RELEASE or _ov("CMAKE_LIBRARY_OUTPUT_DIRECTORY")
  end
  if (_d == nil or _d == "") and (t.type == "STATIC" or t.type == "SHARED" or t.type == "MODULE") then
    _d = _ov("ARCHIVE_OUTPUT_PATH")
    if _d == nil or _d == "" then _d = _ov("LIBRARY_OUTPUT_PATH") end
  elseif (_d == nil or _d == "") and t.type == "EXECUTABLE" then
    _d = _ov("EXECUTABLE_OUTPUT_PATH")
  end
  if _d ~= nil and _d ~= "" then
    _d = expand_all(tostring(_d), t.name)
    _d = _d:gsub("%$<CONFIG>", "")
    _d = _d:gsub("/+$", "")
    if _d == "" then _d = t.dir_bin end
    if _d:sub(1,1) ~= "/" then _d = t.dir_bin .. "/" .. _d end
    return S._norm_abs(_d)
  end
  return t.dir_bin
end
local function target_out_rel(t)
  return S._rel_join(rel_or_abs(CFAKE_BUILDDIR, S._target_out_dir_abs(t)), target_filename(t))
end
local function target_out_abs(t) return S._target_out_dir_abs(t) .. "/" .. target_filename(t) end
S._target_depfile_rel = function(t)
  local b = rel_or_abs(CFAKE_BUILDDIR, t.dir_bin)
  if b == "." then b = "" end
  return (b == "" and "" or (b .. "/")) .. "CMakeFiles/" .. tostring(t.name) .. ".dir/link.d"
end
local function dedupe_list(t)
  local seen = {}; local out = {}
  for _, x in ipairs(t) do if not seen[x] then seen[x] = true; out[#out+1] = x end end
  return out
end
-- expand $<...> in a flags context for a given target: returns list of tokens
-- Collect INTERFACE/PUBLIC includes/defines/opts propagated from linked targets.
local _collect_cache = {}
local _hdr_cache_n = 0
local _hdr_direct_n = 0
local _hdr_cache = nil
local _hdr_direct = nil
local _hdr_closure = nil
local _hdr_memo = nil
S._inc_is_implicit = function(d)
  local s = tostring(d or "")
  -- Compiler implicit include directories are filtered by CMake when
  -- emitting target include flags. Compare raw spellings: CMake keeps
  -- a //include entry from pkg-config even though /include is filtered.
  return s == "/include" or s == "/usr/include" or s == "/usr/local/include"
end
S._get_tgt_var = function(R, t, name)
  if t and t._init_vars and S._TARGET_INIT_VAR_SET[name] then
    local v = t._init_vars[name]
    if S._is_rope(v) then v = S._rope_flat(v) end
    return v
  end
  local d = t and t._dir_rec
  if d and d.vars and d.vars[name] ~= nil then
    local v = d.vars[name]
    if S._is_rope(v) then v = S._rope_flat(v) end
    return v
  end
  local v = R.get_var(name)
  if S._is_rope(v) then v = S._rope_flat(v) end
  return v
end
S._get_tgt_cfg = function(R, t, key)
  local d = t and t._dir_rec
  if d and d.cfg_flags and d.cfg_flags[key] ~= nil then
    local v = d.cfg_flags[key]
    if S._is_rope(v) then v = S._rope_flat(v) end
    return v
  end
  local v = R.get_var(key)
  if S._is_rope(v) then v = S._rope_flat(v) end
  return v or ""
end
S._propagated_link_libs = function(lt)
  if not lt then return {} end
  if lt.imported then
    local _ill = lt.props.INTERFACE_LINK_LIBRARIES
    if S._is_rope(_ill) then _ill = S._rope_flat(_ill) end
    if _ill ~= nil and _ill ~= "" then return list_of(_ill) end
    if lt.link_libs_pub and #lt.link_libs_pub > 0 then return lt.link_libs_pub end
    return lt.link_libs or {}
  end
  if lt.type == "SHARED" or lt.type == "MODULE" then return lt.link_libs_pub or {} end
  if lt.link_libs_pub and next(lt.link_libs_pub) then
    local out, seen = {}, {}
    for _, x in ipairs(lt.link_libs or {}) do out[#out+1] = x; seen[tostring(x)] = true end
    for _, x in ipairs(lt.link_libs_pub) do
      if not seen[tostring(x)] then seen[tostring(x)] = true; out[#out+1] = x end
    end
    return out
  end
  return lt.link_libs or {}
end
function S._target_prop_refs(t, prop)
  local refs = {}
  local function scan(v)
    local s = tostring(v)
    local pat = "%$<TARGET_PROPERTY:([^,<>]+)," .. prop .. ">"
    for tn in s:gmatch(pat) do
      tn = tn:match("^%s*(.-)%s*$")
      if tn ~= "" and not tn:find("$<", 1, true) then refs[tn] = true end
    end
  end
  local arr = (prop == "COMPILE_OPTIONS") and t.opts_priv or t.defs_priv
  for _, x in ipairs(arr or {}) do scan(x) end
  local pv = t.props[prop] or ""
  if type(pv) == "table" and S._is_rope and S._is_rope(pv) then pv = S._rope_flat(pv) end
  if pv ~= "" then for _, x in ipairs(list_of(pv)) do scan(x) end end
  return refs
end
function S._target_closure_names(root)
  local seen = {}
  local function visit(lt)
    if not lt or seen[lt.name] then return end
    seen[lt.name] = true
    local function _visit_lib(raw)
      local s = tostring(raw)
      if s:match("^%$<LINK_ONLY:") then return end
      if s:find("$<", 1, true) then
        local _exp = expand_all(s, lt.name)
        if _exp == "" then return end
        for _piece in _exp:gmatch("[^;%s]+") do
          if not _piece:match("^%$<LINK_ONLY:") then
            local rt = targets[S._resolve_target_for_dir(_piece, lt.dir_src)]
            if rt and rt ~= lt then visit(rt) end
          end
        end
        return
      end
      local rt = targets[S._resolve_target_for_dir(s, lt.dir_src)]
      if rt and rt ~= lt then visit(rt) end
    end
    for _, lib in ipairs(lt.link_libs_pub or {}) do _visit_lib(lib) end
    if lt.imported then
      local ill = lt.props.INTERFACE_LINK_LIBRARIES or ""
      if ill ~= "" then for _, x in ipairs(list_of(ill)) do _visit_lib(x) end end
    end
  end
  local function rootlib(raw)
    local s = tostring(raw)
    if s:match("^%$<LINK_ONLY:") then return end
    if s:find("$<", 1, true) then
      local _exp = expand_all(s, root.name)
      if _exp == "" then return end
      for _piece in _exp:gmatch("[^;%s]+") do
        if not _piece:match("^%$<LINK_ONLY:") then
          local rt = targets[S._resolve_target_for_dir(_piece, root.dir_src)]
          if rt then visit(rt) end
        end
      end
      return
    end
    local rt = targets[S._resolve_target_for_dir(s, root.dir_src)]
    if rt then visit(rt) end
  end
  local function add_refs(tt, prop, seenrefs)
    if not tt or seenrefs[tt.name] then return end
    seenrefs[tt.name] = true
    for _, lib in ipairs(tt.link_libs or {}) do rootlib(lib) end
    if tt.imported then
      local ill = tt.props.INTERFACE_LINK_LIBRARIES or ""
      if ill ~= "" then for _, x in ipairs(list_of(ill)) do rootlib(x) end end
    end
    for tn in pairs(S._target_prop_refs(tt, prop)) do
      local rt = targets[S._resolve_target_for_dir(tn, tt.dir_src)]
      if rt then add_refs(rt, prop, seenrefs) end
    end
  end
  -- Closure of the target passed in (root): its own link interface deps.
  root = root or {}
  for _, lib in ipairs(root.link_libs or {}) do rootlib(lib) end
  if root.imported then
    local ill = root.props.INTERFACE_LINK_LIBRARIES or ""
    if ill ~= "" then for _, x in ipairs(list_of(ill)) do rootlib(x) end end
  end
  return seen
end
function S._target_skip_set(t, prop)
  local refs = S._target_prop_refs(t, prop)
  if not next(refs) then return nil end
  local skip = {}
  local seenrefs = {}
  local function add_refs(tt)
    if not tt or seenrefs[tt.name] then return end
    seenrefs[tt.name] = true
    local names = S._target_closure_names(tt)
    for n in pairs(names) do skip[n] = true end
    for tn in pairs(S._target_prop_refs(tt, prop)) do
      local rt = targets[S._resolve_target_for_dir(tn, tt.dir_src)]
      if rt then add_refs(rt) end
    end
  end
  for tn in pairs(refs) do
    local rt = targets[S._resolve_target_for_dir(tn, t.dir_src)]
    if rt then add_refs(rt) end
  end
  return skip
end
local function collect_link_interface(t, skip_defs, skip_opts)
  local _has_skip = (skip_defs and next(skip_defs)) or (skip_opts and next(skip_opts))
  if not _has_skip and _collect_cache[t.name] then local _c = _collect_cache[t.name]; return _c[1], _c[2], _c[3], _c[4], _c[5] end
  local incs, defs, opts, stds, linkopts = {}, {}, {}, {}, {}
  local seen = {}
  local function visit(lt)
    if not lt or seen[lt.name] then return end
    seen[lt.name] = true
    for _, x in ipairs(lt.linkopts_pub or {}) do linkopts[#linkopts+1] = tostring(x) end
    for _, x in ipairs(lt.includes_pub or {}) do incs[#incs+1] = tostring(x) end
    if truthy(get_var("CMAKE_INCLUDE_CURRENT_DIR_IN_INTERFACE")) and not lt.imported then
      incs[#incs+1] = lt.dir_src
      incs[#incs+1] = lt.dir_bin
    end
    if not (skip_defs and skip_defs[lt.name]) then
      for _, x in ipairs(lt.defs_pub or {}) do defs[#defs+1] = tostring(x) end
    end
    if not (skip_opts and skip_opts[lt.name]) then
      for _, x in ipairs(lt.opts_pub or {}) do opts[#opts+1] = tostring(x) end
    end
    for _, x in ipairs(lt.iface_compile_features or {}) do stds[#stds+1] = tostring(x) end
    if lt.props.INTERFACE_CXX_STANDARD then stds[#stds+1] = "cxx_std_" .. tostring(lt.props.INTERFACE_CXX_STANDARD) end
    if lt.props.INTERFACE_C_STANDARD then stds[#stds+1] = "c_std_" .. tostring(lt.props.INTERFACE_C_STANDARD) end
    if lt.imported then
      if #(lt.includes_pub or {}) == 0 then
        local iid = lt.props.INTERFACE_INCLUDE_DIRECTORIES or ""
        if iid ~= "" then for _, x in ipairs(list_of(iid)) do incs[#incs+1] = tostring(x) end end
      end
      if #(lt.defs_pub or {}) == 0 and not (skip_defs and skip_defs[lt.name]) then
        local icd = lt.props.INTERFACE_COMPILE_DEFINITIONS or ""
        if icd ~= "" then for _, x in ipairs(list_of(icd)) do defs[#defs+1] = tostring(x) end end
      end
      if #(lt.opts_pub or {}) == 0 and not (skip_opts and skip_opts[lt.name]) then
        local ico = lt.props.INTERFACE_COMPILE_OPTIONS or ""
        if ico ~= "" then for _, x in ipairs(list_of(ico)) do opts[#opts+1] = tostring(x) end end
      end
    end

    local function _visit_lib(raw)
      local s = tostring(raw)
      -- LINK_ONLY dependencies participate in linking, not compile usage.
      if s:match("^%$<LINK_ONLY:") then return end
      if s:find("$<", 1, true) then
        local _exp = expand_all(s, lt.name)
        if _exp == "" then return end
        for _piece in _exp:gmatch("[^;%s]+") do
          if not _piece:match("^%$<LINK_ONLY:") then
            local rt = targets[S._resolve_target_for_dir(_piece, lt.dir_src)]
            if rt and rt ~= lt then visit(rt) end
          end
        end
        return
      end
      local rt = targets[S._resolve_target_for_dir(s, lt.dir_src)]
      if rt and rt ~= lt then visit(rt) end
    end
    -- Compile usage follows only the PUBLIC/INTERFACE link interface;
    -- PRIVATE deps of static libraries are LINK_ONLY for consumers.
    for _, lib in ipairs(lt.link_libs_pub or {}) do _visit_lib(lib) end
    if lt.imported then
      local ill = lt.props.INTERFACE_LINK_LIBRARIES or ""
      if ill ~= "" then for _, x in ipairs(list_of(ill)) do _visit_lib(x) end end
    end
  end
  local function _root_lib(raw)
    local s = tostring(raw)
    if s:match("^%$<LINK_ONLY:") then return end
    if s:find("$<", 1, true) then
      local _exp = expand_all(s, t.name)
      if _exp == "" then return end
      for _piece in _exp:gmatch("[^;%s]+") do
        if not _piece:match("^%$<LINK_ONLY:") then
          local rt = targets[S._resolve_target_for_dir(_piece, t.dir_src)]
          if rt then visit(rt) end
        end
      end
      return
    end
    local rt = targets[S._resolve_target_for_dir(s, t.dir_src)]
    if rt then visit(rt) end
  end
  for _, lib in ipairs(t.link_libs or {}) do _root_lib(lib) end
  if not _has_skip then _collect_cache[t.name] = {incs, defs, opts, stds, linkopts} end
  return incs, defs, opts, stds, linkopts
end
S._collect_link_interface = collect_link_interface
local function deps_on_str(t)
  local raw = t.props.DEPENDS_ON or ""
  local autogen_raw = t.props.AUTOGEN_TARGET_DEPENDS or ""
  if autogen_raw ~= "" then
    if raw == "" then raw = autogen_raw else raw = raw .. ";" .. autogen_raw end
  end
  if raw == "" then return "" end
  local parts = {}
  local _seen_dep = {}
  for _, d in ipairs(list_of(raw)) do
    local dd = tostring(d)
    if _seen_dep[dd] then dd = nil end
    _seen_dep[tostring(d)] = true
    if dd ~= nil then
    local dd = tostring(d)
    local rt = targets[resolve_target(dd)]
    if rt and not rt.imported and rt.type ~= "INTERFACE" then parts[#parts+1] = "$(" .. resolve_target(dd) .. "_OUT)"
    elseif rt and rt.type == "INTERFACE" then
      if not dd:find(":", 1, true) and not dd:find("%%", 1, true) then parts[#parts+1] = dd end
    elseif custom_targets[dd] then parts[#parts+1] = dd
    elseif generated and generated[dd] then parts[#parts+1] = dd
    elseif dd:sub(1,1) == "/" and generated and generated[rel_or_abs(CFAKE_BUILDDIR, dd)] then parts[#parts+1] = rel_or_abs(CFAKE_BUILDDIR, dd)
    elseif dd:sub(1,1) == "/" then parts[#parts+1] = rel_or_abs(CFAKE_BUILDDIR, dd)
    else parts[#parts+1] = dd end
    end
  end
  return table.concat(parts, " ")
end
S._xtok_cache = S._xtok_cache or {}
S._xtok_stats = S._xtok_stats or {hit = 0, miss = 0}
local function expand_tokens_for_target(tokens, tname)
  local _ckey = nil
  if tokens ~= nil and #tokens <= 64 then
    local _parts = {tostring(tname), tostring(S._genex_lang or "")}
    for _, _tk in ipairs(tokens) do _parts[#_parts+1] = tostring(_tk) end
    _ckey = table.concat(_parts, "\0")
    local _hit = S._xtok_cache[_ckey]
    if _hit ~= nil then S._xtok_stats.hit = S._xtok_stats.hit + 1; return _hit end
    S._xtok_stats.miss = S._xtok_stats.miss + 1
  end
  local out = {}
  local flat = {}
  for _, tok in ipairs(tokens or {}) do
    local _ts = tostring(tok)
    if _ts:find("$<", 1, true) then
      local _bi0 = _ts:match("^%$<BUILD_INTERFACE:(.*)>$")
      if _bi0 ~= nil then
        for _, _p0 in ipairs(list_of(expand_vars(_bi0))) do flat[#flat+1] = _p0 end
      elseif _ts:match("^%$<INSTALL_INTERFACE:(.*)>$") ~= nil then
        -- drop install interface token
      else
        flat[#flat+1] = _ts
      end
    else
      for _, part in ipairs(list_of(_ts)) do flat[#flat+1] = part end
    end
  end
  for _, tok in ipairs(flat) do
    local s = tostring(tok)
    -- BUILD_INTERFACE:content -> content ; INSTALL_INTERFACE:content -> drop
    local _lk = s:match("^LINKER:(.*)$")
    local _sh = s:match("^SHELL:(.*)$")
    if _lk ~= nil then out[#out+1] = "-Wl," .. _lk
    elseif _sh ~= nil then out[#out+1] = _sh
    else
    local bi = s:match("^%$<BUILD_INTERFACE:(.*)>$")
    local ii = s:match("^%$<INSTALL_INTERFACE:(.*)>$")
    if bi ~= nil then
      for _, _p1 in ipairs(list_of(expand_vars(bi))) do out[#out+1] = _p1 end
    elseif ii ~= nil then -- drop
    elseif s:find("$<", 1, true) then
      local e = expand_all(s, tname)
      if e ~= "" then
        if e:find(";", 1, true) then for item in e:gmatch("[^;]+") do out[#out+1] = item end
        else out[#out+1] = e end
      end
    else out[#out+1] = s end
    end
  end
  if _ckey ~= nil then S._xtok_cache[_ckey] = out end
  return out
end
S._expand_tokens_for_target = expand_tokens_for_target
-- transitive link closure (plain tokens + $(X_OUT) refs), cycle-safe, order-preserving
local function emit_imported_links(lt, lo, out, seen)
  local lname = lt.name
  if seen[lname] then return end
  seen[lname] = true
  -- Link directories: oracle turns INTERFACE_LINK_DIRECTORIES into
  -- -L flags in front of the -l tokens. Emit them raw; the caller
  -- splices -L tokens into the link line (they are harmless ld args).
  local _ild = lt.props.INTERFACE_LINK_DIRECTORIES or ""
  if _ild ~= "" then
    for _, _d in ipairs(list_of(_ild)) do
      local _ds = tostring(_d)
      local _dk = _ds:gsub("/+$", "")
      if _ds ~= "" and _dk ~= "/lib" and _dk ~= "/lib64" and _dk ~= "/usr/lib" and _dk ~= "/usr/lib64" then out[#out+1] = "-L" .. _ds end
    end
  end
  local pcm = lt.props.INTERFACE_PKGCONFIG_MODULE or lt.props.CFAKE_PKGCONFIG_MODULE or ""
  if pcm ~= "" then
    local pc = pkg_try(pcm)
    if pc then
      local _pctoks = {}
      local _pcl = {}
      for tok in pc:gmatch("%S+") do
        _pctoks[#_pctoks+1] = tok
        if tok:sub(1, 2) == "-L" then _pcl[#_pcl+1] = tok:sub(3) end
      end
      for _, tok in ipairs(_pctoks) do
        local pre = tok:sub(1, 2)
        if pre == "-I" or pre == "-D" or pre == "-L" then
        elseif tok == "-pthread" or (pre == "-f" or pre == "-W" or pre == "-m" or pre == "-O" or pre == "-g") and not tok:match("^%-Wl,") then
        elseif pre == "-l" then
          local nm = tok:sub(3)
          local abs = nil
          for _, d in ipairs(_pcl) do
            local dd = tostring(d)
            for _, ext in ipairs({".so", ".a"}) do
              local cand = dd .. "/lib" .. nm .. ext
              if file_exists(cand) then abs = cand; break end
            end
            if abs then break end
          end
          if not abs then abs = S._resolve_lib_abs(nm) end
          out[#out+1] = abs or tok
        else out[#out+1] = tok end
      end
      return
    end
  end
  local _loc0 = lt.props.IMPORTED_LOCATION or ""
  if _loc0 == "" then
    for _k, _v in pairs(lt.props) do
      if _k:match("^IMPORTED_LOCATION") and _v ~= "" then _loc0 = _v; break end
    end
  end
  if _loc0 ~= "" then
    -- Config-specific location (Qt5 RELEASE): emit it. The generic
    -- IMPORTED_LOCATION fallback below also covers this, but the
    -- early emit here previously skipped INTERFACE_LINK_LIBRARIES
    -- handling for such targets.
    out[#out+1] = _loc0
    local ill0 = lt.props.INTERFACE_LINK_LIBRARIES or ""
    if ill0 == "" then
      local _ll = lt.link_libs_pub or lt.link_libs or {}
      if #_ll > 0 then ill0 = join_list(_ll) end
    end
    if ill0 ~= "" then
      for _, x in ipairs(list_of(ill0)) do
        local xs = tostring(x)
        local rt = targets[S._resolve_target_for_dir(xs, lt.dir_src)]
        if rt and rt ~= lt then
          if rt.imported then emit_imported_links(rt, xs, out, seen)
          elseif rt.type ~= "INTERFACE" then out[#out+1] = "$(" .. resolve_target(xs) .. "_OUT)" end
        elseif xs == "" then
          -- skip empty element (trailing ; in Qt5 config values)
        elseif xs:sub(1,2) == "-l" or xs:sub(1,1) == "-" or xs:sub(1,1) == "$" or xs:find("/", 1, true) then
          out[#out+1] = xs
        else out[#out+1] = "-l" .. xs end
      end
    end
    return
  end
  local ill = lt.props.INTERFACE_LINK_LIBRARIES or ""
  if ill == "" then
    local _ll = lt.link_libs_pub or lt.link_libs or {}
    if #_ll > 0 then ill = join_list(_ll) end
  end
  if ill ~= "" then
    for _, x in ipairs(list_of(ill)) do
      local xs = tostring(x)
      local rt = targets[S._resolve_target_for_dir(xs, lt.dir_src)]
      if rt and rt ~= lt then
        if rt.imported then emit_imported_links(rt, xs, out, seen)
        elseif rt.type ~= "INTERFACE" then out[#out+1] = "$(" .. resolve_target(xs) .. "_OUT)" end
      elseif xs == "" then
        -- skip empty element
      elseif xs:sub(1,2) == "-l" or xs:sub(1,1) == "-" or xs:sub(1,1) == "$" or xs:find("/", 1, true) then
        out[#out+1] = xs
      else
        out[#out+1] = "-l" .. xs
      end
    end
    return
  end
  local loc = lt.props.IMPORTED_LOCATION or ""
  if loc == "" then
    for _k, _v in pairs(lt.props) do
      if _k:match("^IMPORTED_LOCATION") and _v ~= "" then loc = _v; break end
    end
  end
  if loc ~= "" then out[#out+1] = loc; return end
  local _libname = lt.props.IMPORTED_LIBNAME or ""
  if _libname ~= "" then
    if _libname:sub(1,2) == "-l" or _libname:sub(1,1) == "/" or _libname:sub(1,1) == "-" then out[#out+1] = _libname
    else out[#out+1] = "-l" .. _libname:gsub("^lib", "") end
    return
  end
  -- imported interface with no location/libname: empty interface (Qt Wrap* pattern) emits nothing
  if lt.type == "INTERFACE" or lt.type == "INTERFACE_LIBRARY" then return end
  -- last resort: plain -l<base> (strip namespace)
  local base = tostring(lo or lname):gsub("^.*::", "")
  if base ~= "" then out[#out+1] = "-l" .. base end
end
local function _whole_archive_members(shared_t)
  -- Set of STATIC target names inside the -Wl,--whole-archive segment of
  -- shared_t's own link libraries. Cached per target name.
  local key = "_wam_" .. shared_t.name
  if _whole_archive_members_cache and _whole_archive_members_cache[key] then return _whole_archive_members_cache[key] end
  _whole_archive_members_cache = _whole_archive_members_cache or {}
  local members = {}
  local in_whole = false
  local function walk(tt, depth)
    if depth > 64 then return end
    for _, lib in ipairs(tt.link_libs or {}) do
      local s = tostring(lib)
      if s == "-Wl,--whole-archive" then in_whole = true
      elseif s == "-Wl,--no-whole-archive" then in_whole = false
      else
        local lo = s:match("^%$<LINK_ONLY:(.*)>$") or s
        local lt = targets[S._resolve_target_for_dir(lo, tt.dir_src)]
        if lt and lt.type == "STATIC" and in_whole then members[lt.name] = true end
        if lt and lt.type == "STATIC" then walk(lt, depth + 1) end
      end
    end
  end
  walk(shared_t, 0)
  _whole_archive_members_cache[key] = members
  return members
end
local _whole_archive_members_cache = nil
-- Static cycles (mysys <-> dbug): the linker scans left to right, so a
-- library needed again later must repeat. Upstream cmake repeats each
-- strongly connected component of static targets exactly twice and then
-- stops. We do the same: the emitter precomputes, per top-level target,
-- the set of static targets that sit on a cycle (in_cycle), and the walk
-- below caps every static target at 2 emissions. Acyclic targets emit
-- once, so dense DAGs (LLVM) stay linear instead of exponential.
-- Whole-archive mode still emits exactly once (see below).
local function _static_cycle_nodes(root)
  -- root: target table. Returns set name->true for STATIC targets of the
  -- reachable graph that lie on a directed cycle (Tarjan SCC, size>1 or
  -- self-loop). Only follows non-imported STATIC/SHARED/INTERFACE edges.
  local index = {}; local low = {}; local onstk = {}; local stk = {}
  local counter = 0; local result = {}
  local function edges(tt)
    local es = {}
    for _, lib in ipairs(tt.link_libs or {}) do
      local s = tostring(lib)
      if s == "-Wl,--whole-archive" or s == "-Wl,--no-whole-archive" then
        -- whole-archive edges still create dependencies; skip markers
      else
        local lo = s:match("^%$<LINK_ONLY:(.*)>$") or s
        local lt = targets[S._resolve_target_for_dir(lo, tt.dir_src)]
        if lt and not lt.imported and lt.type ~= "INTERFACE" then es[#es+1] = lt end
      end
    end
    return es
  end
  local _sc_depth = 0
  local function strongconnect(v)
    _sc_depth = _sc_depth + 1
    if _sc_depth > 4000 then return end
    index[v.name] = counter; low[v.name] = counter; counter = counter + 1
    stk[#stk+1] = v; onstk[v.name] = true
    for _, w in ipairs(edges(v)) do
      if index[w.name] == nil then
        strongconnect(w)
        low[v.name] = math.min(low[v.name], low[w.name])
      elseif onstk[w.name] then
        low[v.name] = math.min(low[v.name], index[w.name])
      end
    end
    if low[v.name] == index[v.name] then
      local comp = {}
      while true do
        local w = stk[#stk]; stk[#stk] = nil; onstk[w.name] = nil
        comp[#comp+1] = w
        if w == v then break end
      end
      if #comp > 1 then
        for _, w in ipairs(comp) do if w.type == "STATIC" then result[w.name] = true end end
      else
        local w = comp[1]
        for _, x in ipairs(edges(w)) do
          if x == w and w.type == "STATIC" then result[w.name] = true end
        end
      end
    end
  end
  if root then strongconnect(root) end
  return result
end

-- cmake emits link libraries in the topological order of the component
-- graph: every static archive appears after all the archives that use
-- it, so one pass is enough for a DAG. The DFS first-occurrence walk
-- below cannot do that for large diamonds (LLVM), where the same
-- archive is needed again from a branch visited later. Reorder the
-- static archive tokens into that topological order at the top level.
S._static_topo_list = function(root)
  -- Kahn topological sort over the reachable non-imported targets,
  -- keeping the discovery order between independent entries (cmake
  -- orders the component graph the same way).
  local disc, deps, dep_count = {}, {}, {}
  local _n_disc = 0
  local function collect(lt)
    if disc[lt.name] then return end
    _n_disc = _n_disc + 1
    disc[lt.name] = _n_disc
    deps[lt.name] = {}
    -- The root's own link line uses its private deps too; everything
    -- reached from it propagates only the PUBLIC ones.
    local libs = (lt == root) and (lt.link_libs or {}) or (S._propagated_link_libs(lt) or {})
    for _, lib in ipairs(libs) do
      local sv = tostring(lib)
      local e = sv
      if e:find("$<", 1, true) then e = expand_all(e, lt.name) end
      for _p in e:gmatch("[^;%s]+") do
        local lo = _p:match("^%$<LINK_ONLY:(.*)>$") or _p
        local rt = targets[S._resolve_target_for_dir(lo, lt.dir_src)]
        if rt and not rt.imported and rt.type ~= "EXECUTABLE" then
          if not deps[lt.name][rt.name] then
            deps[lt.name][rt.name] = true
          end
          collect(rt)
        end
      end
    end
  end
  collect(root)
  -- dep_count[n] = how many targets require n. A target is emitted only
  -- once every one of its users has been emitted.
  for n, d in pairs(deps) do
    for dn in pairs(d) do dep_count[dn] = (dep_count[dn] or 0) + 1 end
  end
  local names = {}
  for n in pairs(disc) do names[#names+1] = n end
  table.sort(names, function(a, b) return disc[a] < disc[b] end)
  local ready = {}
  for _, n in ipairs(names) do if (dep_count[n] or 0) == 0 then ready[#ready+1] = n end end
  local order, done = {}, {}
  while #ready > 0 do
    table.sort(ready, function(a, b) return disc[a] < disc[b] end)
    local n = table.remove(ready, 1)
    if not done[n] then
      done[n] = true
      local t = targets[n]
      if t and t.type == "STATIC" then order[#order+1] = n end
      for dn in pairs(deps[n]) do
        dep_count[dn] = (dep_count[dn] or 0) - 1
        if (dep_count[dn] or 0) <= 0 and not done[dn] then ready[#ready+1] = dn end
      end
    end
  end
  -- Anything left sits on a cycle: append in discovery order so the
  -- existing cycle epilogue can repeat it.
  for _, n in ipairs(names) do
    if not done[n] then
      local t = targets[n]
      if t and t.type == "STATIC" then order[#order+1] = n end
    end
  end
  return order
end

S._apply_static_topo = function(root, out)
  for _, tok in ipairs(out) do
    if tostring(tok):find("--whole%-archive") then return end
  end
  local list = S._static_topo_list(root)
  if #list == 0 then return end
  local toks, set = {}, {}
  for _, n in ipairs(list) do
    local tk = "$(" .. n .. "_OUT)"
    toks[#toks+1] = tk; set[tk] = true
  end
  local newout, placed = {}, false
  for _, tok in ipairs(out) do
    if type(tok) == "string" and set[tok] then
      if not placed then
        -- First archive slot holds the whole topological order.
        for _, tt in ipairs(toks) do newout[#newout+1] = tt end
        placed = true
      else
        -- A later occurrence of an archive is a project-declared
        -- repeat (graphite2 links its base archive twice); keep it.
        newout[#newout+1] = tok
      end
    else
      newout[#newout+1] = tok
    end
  end
  if placed then
    for i = 1, #out do out[i] = nil end
    for i, v in ipairs(newout) do out[i] = v end
  end
end

local function link_closure(t, seen_targets, out, outdirs)
  -- seen_targets is the per-link-line emitted set (never cleared): first
  -- occurrence wins. Without this, dense DAGs (LLVM) blow up exponentially.
  -- Whole-archive mode: inside -Wl,--whole-archive .. -Wl,--no-whole-archive
  -- a static archive must be emitted exactly once (deduped). The linker then
  -- pulls whole archives; repeats cause multiple-definition errors because
  -- the whole archive content is loaded on every occurrence.
  local _is_top_entry = (seen_targets == nil) or (next(seen_targets) == nil)
  seen_targets = seen_targets or {}
  local _whole = seen_targets.__whole or false
  -- Shared targets already emitted on this line outside whole-archive:
  -- their whole-archive contents must not be emitted again (double init).
  if not seen_targets.__dylib_members then
    seen_targets.__dylib_members = {}
    if not seen_targets.__top then seen_targets.__top = true end
  end
  if not seen_targets.__root then seen_targets.__root = t end
  if seen_targets.__in_cycle == nil then
    seen_targets.__in_cycle = _static_cycle_nodes(t)
    -- A dependent of a cycle can still need the cycle again after it
    -- (mysys_ssl -> mysys in MySQL, undeclared). Repeat the whole cycle
    -- segment there: record member tokens in first-emission order. The
    -- top-level caller appends this segment again at the end.
    seen_targets.__cycle_segment = {}
    seen_targets.__cycle_seen = {}
    seen_targets.__segment = {}
    seen_targets.__segment_seen = {}
  end
  local _libs = {}
  -- Plain -l flags from this target own link list must repeat after
  -- the static segment repeats: a static archive pulled in late
  -- (dolphin core -> State.cpp -> lzo) needs its provider again at
  -- the end. Record direct plain flags in emission order; the
  -- top-entry epilogue re-emits them after the segment repeats,
  -- mirroring oracle which repeats -llzo2 after the second libcore.
  seen_targets.__plain_flags = seen_targets.__plain_flags or {}
  if not seen_targets.__plain_seen then seen_targets.__plain_seen = {} end
  local _closure_libs = (t == seen_targets.__root) and (t.link_libs or {}) or S._propagated_link_libs(t)
  for _, lib in ipairs(_closure_libs) do
    local s0 = tostring(lib)
    if s0:find("$<", 1, true) then
      local e0 = expand_all(s0, t.name)
      -- Genex results can be space-joined flag strings (pkg-config style
      -- inside $<BUILD_INTERFACE:...>). Split on semicolons and spaces.
      if e0 ~= "" then for _p in e0:gmatch("[^;%s]+") do _libs[#_libs+1] = _p end end
    else _libs[#_libs+1] = s0 end
  end
  for _, lib in ipairs(_libs) do
    local s = tostring(lib)
    if s == "-Wl,--whole-archive" then _whole = true; seen_targets.__whole = true
    elseif s == "-Wl,--no-whole-archive" then _whole = false; seen_targets.__whole = false end
    local loop_whole = _whole
    local lo = s:match("^%$<LINK_ONLY:(.*)>$") or s
    local resolved = S._resolve_target_for_dir(lo, t.dir_src)
    local lt = targets[resolved]
    if lt and not lt.imported then
      -- Executables with ENABLE_EXPORTS link only for their exported
      -- symbols: oracle emits nothing for them on the consumer link
      -- line (the module resolves symbols from the host executable
      -- at dlopen time) and adds -Wl,--export-dynamic -rdynamic to
      -- the executable itself. Emit no token here.
      if lt.type == "EXECUTABLE" then
        -- fall through: no $(OUT) token, no recursion
      elseif loop_whole and lt.type == "STATIC" then
        if seen_targets.__dylib_members[resolved] then
          -- already inside the dylib linked above; emitting again double-
          -- registers globals (LLVM CommandLine categories abort).
        elseif not seen_targets[resolved] then
          seen_targets[resolved] = 1
          out[#out+1] = "$(" .. resolved .. "_OUT)"
          link_closure(lt, seen_targets, out, outdirs)
        end
      else
      local _prev = seen_targets[resolved]
      if _prev and lt.type == "STATIC" and _prev < 6 then
        -- Later occurrence of an already emitted static archive: the
        -- linker needs it again here. Emit the archive only; its deps
        -- repeat via the trailing segment pass, not by recursion
        -- (recursive completion loops forever on a true cycle).
        seen_targets[resolved] = _prev + 1
        out[#out+1] = "$(" .. resolved .. "_OUT)"
        -- The repeated archive's own dependencies must follow it
        -- again: cmake re-emits the whole pending component chain.
        -- Without this a static lib that needs an archive emitted
        -- earlier (mbedtls -> mbedcrypto) stays unresolved.
        link_closure(lt, seen_targets, out, outdirs)
      elseif not _prev then
        seen_targets[resolved] = 1
        if lt.type ~= "INTERFACE" then out[#out+1] = "$(" .. resolved .. "_OUT)" end
        if lt.type == "STATIC" and not seen_targets.__cycle_seen[resolved] then
          seen_targets.__cycle_seen[resolved] = true
          seen_targets.__cycle_segment[#seen_targets.__cycle_segment+1] = "$(" .. resolved .. "_OUT)"
        end
        if lt.type == "STATIC" and not seen_targets.__segment_seen[resolved] then
          seen_targets.__segment_seen[resolved] = true
          seen_targets.__segment[#seen_targets.__segment+1] = "$(" .. resolved .. "_OUT)"
        end
        if lt.type == "SHARED" or lt.type == "MODULE" then
          local _m = _whole_archive_members(lt)
          for _mn in pairs(_m) do seen_targets.__dylib_members[_mn] = true end
        end
        link_closure(lt, seen_targets, out, outdirs)
      end
      end
    elseif lt and lt.imported then
      -- CMake appends an imported INTERFACE library link interface
      -- after the consumer direct libraries; the wrapper position in
      -- target_link_libraries does not place Qt5 libs there.
      if (lt.type == "INTERFACE" or lt.type == "INTERFACE_LIBRARY")
         and tostring(lt.props.IMPORTED_LOCATION or "") == ""
         and tostring(lt.props.IMPORTED_LOCATION_RELEASE or "") == ""
         and tostring(lt.props.IMPORTED_LIBNAME or "") == ""
         and tostring(lt.props.INTERFACE_PKGCONFIG_MODULE or lt.props.CFAKE_PKGCONFIG_MODULE or "") == "" then
        if not seen_targets.__deferred_imports then seen_targets.__deferred_imports = {} end
        seen_targets.__deferred_imports[#seen_targets.__deferred_imports+1] = {lt=lt, lo=lo}
      else
        if not seen_targets.__imported_seen then seen_targets.__imported_seen = {} end
        emit_imported_links(lt, lo, out, seen_targets.__imported_seen)
      end
    else
      local e = expand_all(lo, t.name)
      if e ~= "" then
        local _is_plain = false
        if e:find(";", 1, true) then for item in e:gmatch("[^;]+") do out[#out+1] = item; if item:sub(1,2) == "-l" then _is_plain = item end end
        elseif e:sub(1,2) == "-l" or e:sub(1,1) == "-" or e:sub(1,1) == "$" or e:find("/", 1, true) or e:find("%.", 1, true) then out[#out+1] = e; _is_plain = e
        else out[#out+1] = "-l" .. e; _is_plain = "-l" .. e end
        if _is_plain and not seen_targets.__plain_seen[_is_plain] then
          seen_targets.__plain_seen[_is_plain] = true
          seen_targets.__plain_flags[#seen_targets.__plain_flags+1] = _is_plain
        end
      end
    end
  end
  if _is_top_entry then S._apply_static_topo(seen_targets.__root or t, out) end
  local _has_cycle = false
  if seen_targets.__in_cycle then for _k in pairs(seen_targets.__in_cycle) do _has_cycle = true; break end end
  if _is_top_entry and _has_cycle and seen_targets.__cycle_segment and #seen_targets.__cycle_segment > 0 then
    -- Second pass over the cycle segment, after all dependents. This
    -- satisfies undeclared back-edges (upstream cmake repeats the whole
    -- SCC) without symbol scanning.
    for _, tok in ipairs(seen_targets.__cycle_segment) do out[#out+1] = tok end
  end
  if _is_top_entry and _has_cycle and seen_targets.__segment and #seen_targets.__segment > 1 then
    -- Repeat the whole static segment until every token has appeared
    -- four times in total. One repeat covers ordinary back-edges
    -- (test-chat -> server-context -> llama-common). The second repeat
    -- covers vtable bases: an object pulled in late carries a vtable
    -- that references base-class methods in an earlier archive, which
    -- the linker only resolves on a further pass. Shared libraries
    -- and plain flags stay single. This is the generic upstream-style
    -- fix for mutually dependent archives; no symbol scanning.
    local _in_out = {}
    for _, tok in ipairs(out) do _in_out[tok] = (_in_out[tok] or 0) + 1 end
    -- Repeat the segment as a block, not per-token runs: dependencies
    -- must appear in segment order on every pass, or a late object's
    -- needs (BitReader -> Core/Support) miss their providers again.
    local _need = true
    while _need do
      _need = false
      for _, tok in ipairs(seen_targets.__segment) do
        if (_in_out[tok] or 0) < 4 then out[#out+1] = tok; _in_out[tok] = (_in_out[tok] or 0) + 1; _need = true end
      end
    end
    -- Trailing plain -l providers for archives pulled in by the
    -- repeats above (dolphin: -llzo2 after the final libcore).
    -- Emit each distinct plain flag once at the very end.
    for _, _pf in ipairs(seen_targets.__plain_flags or {}) do out[#out+1] = _pf end
  end
  if _is_top_entry and seen_targets.__deferred_imports then
    if not seen_targets.__imported_seen then seen_targets.__imported_seen = {} end
    for _, _di in ipairs(seen_targets.__deferred_imports) do
      emit_imported_links(_di.lt, _di.lo, out, seen_targets.__imported_seen)
    end
  end
  return out
end

-- Translate "${CMAKE_COMMAND} -Dk=v ... -P script.cmake" (configure-time
-- script mode, used by copy_csocket_cmd.cmake style helpers) into a shell
-- command, or return nil when the script uses constructs we do not support.
-- Supported script subset: file(READ/WRITE), string(REPLACE), set().
script_mode_command = function(cmd)
  if not cmd or #cmd == 0 then return nil end
  -- List-valued tokens: expand each arg; a token that expands to a
  -- ';' list (LUA_CPATH=/lib/lua/5.1/?.so\;\; from an unquoted
  -- \001-joined pair) has already been split at eval time into
  -- separate args, empties included. Drop empty args here so the
  -- trailing ';;' cannot inject a stray empty command word ('').
  do
    local _nc = {}
    for _i = 1, #cmd do
      local _raw = tostring(cmd[_i])
      if _raw ~= "" and _raw ~= "\001EMPTY\001" then _nc[#_nc+1] = cmd[_i] end
    end
    cmd = _nc
    if #cmd == 0 then return nil end
  end
  -- legacy custom-command form: COMMAND ${CMAKE_COMMAND} ARGS -E ...
  if tostring(cmd[2] or "") == "ARGS" then
    local _nc = {}
    for _i = 1, #cmd do if _i ~= 2 then _nc[#_nc+1] = cmd[_i] end end
    cmd = _nc
    if #cmd == 0 then return nil end
  end
  local first = tostring(cmd[1] or "")
  if #cmd == 1 and first:find(";", 1, true) then
    local _exp = expand_all(first, nil)
    local _parts = {}
    for _p in _exp:gmatch("[^;]+") do _parts[#_parts+1] = _p end
    if #_parts >= 2 then return script_mode_command(_parts) end
    return nil
  end
  if first ~= "cfake" and first ~= "${CMAKE_COMMAND}" and first ~= "cmake" and first ~= "cfake" and not first:match("/cfake$") and not first:match("/cmake$") and not first:match("/cmake%-repl$") and not first:match("cfake%-lua") and not first:match("cfake%-jit") then
    local _ef = expand_all(first, nil)
    if _ef ~= "cfake" and _ef ~= "cmake" and _ef ~= "cfake" and not _ef:match("/cfake$") and not _ef:match("/cmake$") and not _ef:match("/cmake%-repl$") and not _ef:match("cfake%-") then return nil end
    first = _ef
  end
  if tostring(cmd[2] or "") == "-E" then
    local sub = tostring(cmd[3] or ""):lower()
    local rest = {}
    for _i = 4, #cmd do rest[#rest+1] = tostring(cmd[_i]) end
    local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
    local function joined() local o = {}; for _, a in ipairs(rest) do o[#o+1] = shq(expand_all(tostring(a), nil)) end; return table.concat(o, " ") end
    if sub == "tar" and #rest >= 2 then
      -- cmake -E tar <czf|cjf| show...> <archive> <files...>
      -- busybox tar has no xz: route J through xz explicitly (works everywhere xz exists)
      local mode = tostring(rest[1])
      local arch = expand_all(tostring(rest[2]), nil)
      local files = {}
      for _i = 3, #rest do files[#files+1] = shq(expand_all(tostring(rest[_i]), nil)) end
      local fl = table.concat(files, " ")
      if mode == "cJf" then
        return "tar cf - " .. fl .. " | { if [ -x /opt/xz/bin/xz ]; then /opt/xz/bin/xz -c; elif command -v xz >/dev/null 2>&1; then xz -c; else echo 'cfake: xz not found, cannot create .tar.xz' >&2; exit 1; fi; } > " .. shq(arch)
      elseif mode:sub(1,1) == "x" then
        if arch:sub(-4) == ".zip" then
          if #files == 0 then
            return "if command -v unzip >/dev/null 2>&1; then unzip -o -q " .. shq(arch) .. "; else echo 'cfake: unzip not found, cannot extract .zip' >&2; exit 1; fi"
          end
          return "if command -v unzip >/dev/null 2>&1; then unzip -o -q " .. shq(arch) .. " " .. fl .. "; else echo 'cfake: unzip not found, cannot extract .zip' >&2; exit 1; fi"
        end
        local _flags = "x"
        if mode:find("z", 1, true) then _flags = _flags .. "z" end
        if mode:find("j", 1, true) then _flags = _flags .. "j" end
        if mode:find("J", 1, true) then _flags = _flags .. "J" end
        if #files == 0 then return "tar " .. _flags .. "f " .. shq(arch) end
        return "tar " .. _flags .. "f " .. shq(arch) .. " " .. fl
      end
      return "tar " .. mode .. " " .. shq(arch) .. " " .. fl
    elseif sub == "echo" then
      local _parts = {}
      for _, _a in ipairs(rest) do
        local _e = expand_all(tostring(_a), nil)
        if _e == ">" or _e == ">>" then _parts[#_parts+1] = _e else _parts[#_parts+1] = shq(_e) end
      end
      return "echo " .. table.concat(_parts, " ")
    elseif sub == "true" then return "true"
    elseif sub == "false" then return "false"
    elseif sub == "copy" and #rest >= 2 then return "cp -- " .. shq(expand_all(tostring(rest[1]), nil)) .. " " .. shq(expand_all(tostring(rest[2]), nil))
    elseif sub == "copy_if_different" and #rest >= 2 then return "cmp -s -- " .. shq(expand_all(tostring(rest[1]), nil)) .. " " .. shq(expand_all(tostring(rest[2]), nil)) .. " || cp -- " .. shq(expand_all(tostring(rest[1]), nil)) .. " " .. shq(expand_all(tostring(rest[2]), nil))
    elseif sub == "copy_directory" and #rest >= 2 then
      local _cs = expand_all(tostring(rest[1]), nil):gsub("/+$", "")
      local _cd2 = expand_all(tostring(rest[2]), nil)
      local _cmd = "mkdir -p -- " .. shq(_cd2) .. " && cp -a -- " .. shq(_cs .. "/.") .. " " .. shq(_cd2 .. "/")
      return "{ if command -v flock >/dev/null 2>&1; then ( flock 9 && " .. _cmd .. " ) 9>/tmp/cfake-copy.lock; else " .. _cmd .. "; fi; }"
    elseif sub == "make_directory" and #rest >= 1 then return "mkdir -p -- " .. joined()
    elseif sub == "remove" then
      local _parts = {}
      for _, _a in ipairs(rest) do
        local _e = expand_all(tostring(_a), nil)
        if _e:sub(1,1) == "-" then _parts[#_parts+1] = _e else _parts[#_parts+1] = shq(_e) end
      end
      return "rm -f -- " .. table.concat(_parts, " ")
    elseif sub == "rm" or sub == "remove_directory" then
      local _files = {}
      for _, _a in ipairs(rest) do
        local _e = expand_all(tostring(_a), nil)
        if _e:sub(1,1) ~= "-" and _e ~= "" then _files[#_files+1] = shq(_e) end
      end
      return "rm -rf -- " .. table.concat(_files, " ")
    elseif sub == "env" then
      -- cmake -E env [NAME=val ...] cmd...  ->  NAME=val ... cmd...
      -- Literal assignment tokens (FOO=bar, LUA_CPATH=...;;) reach the
      -- shell verbatim. Never quote the assignment word: a quoted first
      -- token shifts the command name and the shell finds no command.
      local _parts = {}
      local _i = 1
      while _i <= #rest do
        local _e = expand_all(tostring(rest[_i]), nil)
        if _e:match("^[A-Za-z_][A-Za-z0-9_]*=") then _parts[#_parts+1] = _e
        else break end
        _i = _i + 1
      end
      for _j = _i, #rest do
        local _e2 = expand_all(tostring(rest[_j]), nil)
        if _j == _i then
          -- Nested cmake -E ... : flatten inner via recursion so the
          -- inner subcommand becomes shell (echo, copy, touch...).
          -- A bare cfake/cmake binary name here is opaque: quoting it
          -- runs cfake as a configure tool, wrong. Only -E forms flatten.
          local _inner = nil
          if tostring(rest[_j+1] or "") == "-E" then
            local _sub2 = {}
            for _k = _j, #rest do _sub2[#_sub2+1] = tostring(rest[_k]) end
            _inner = script_mode_command(_sub2)
          end
          if _inner then _parts[#_parts+1] = _inner
          elseif _e2 == ">" or _e2 == ">>" or _e2 == "<" or _e2 == "&&" or _e2 == "||" or _e2 == "|" or _e2 == ";" then _parts[#_parts+1] = _e2
          else _parts[#_parts+1] = shq(_e2) end
        elseif _e2 == ">" or _e2 == ">>" or _e2 == "<" or _e2 == "&&" or _e2 == "||" or _e2 == "|" or _e2 == ";" then _parts[#_parts+1] = _e2
        else _parts[#_parts+1] = shq(_e2) end
      end
      return table.concat(_parts, " ")
    elseif sub == "chdir" and #rest >= 2 then
      local _dir = expand_all(tostring(rest[1]), nil)
      local _cmdparts = {}
      for _i = 2, #rest do
        local _e = expand_all(tostring(rest[_i]), nil)
        if _i == 2 then
          local _rt = targets[resolve_target(_e)]
          if _rt and not _rt.imported and _rt.type ~= "INTERFACE" then
            _cmdparts[#_cmdparts+1] = "\003$(" .. resolve_target(_e) .. "_OUT_ABS)"
          elseif _e == ">" or _e == ">>" or _e == "<" or _e == "&&" or _e == "||" or _e == "|" or _e == ";" then _cmdparts[#_cmdparts+1] = _e
          else _cmdparts[#_cmdparts+1] = shq(_e) end
        elseif _e == ">" or _e == ">>" or _e == "<" or _e == "&&" or _e == "||" or _e == "|" or _e == ";" then _cmdparts[#_cmdparts+1] = _e
        else _cmdparts[#_cmdparts+1] = shq(_e) end
      end
      return "(cd " .. shq(_dir) .. " && " .. table.concat(_cmdparts, " ") .. ")"
    elseif sub == "create_symlink" and #rest >= 2 then
      return "rm -f -- " .. shq(expand_all(tostring(rest[2]), nil)) .. " && ln -sfn -- " .. shq(expand_all(tostring(rest[1]), nil)) .. " " .. shq(expand_all(tostring(rest[2]), nil))
    elseif sub == "remove_directory" then return "rm -rf -- " .. joined()
    elseif sub == "touch" then return "touch -- " .. joined()
    elseif sub == "touch_nocreate" then
      -- Update mtime only when the file exists (WebKit LLIntAssembly
      -- stamp). test -f guards each file; missing files stay missing.
      local _parts = {}
      for _, _a in ipairs(rest) do
        local _e = shq(expand_all(tostring(_a), nil))
        _parts[#_parts+1] = "test -f " .. _e .. " && touch -- " .. _e .. " || true"
      end
      return table.concat(_parts, " && ")
    elseif sub == "rename" and #rest >= 2 then return "mv -- " .. shq(expand_all(tostring(rest[1]), nil)) .. " " .. shq(expand_all(tostring(rest[2]), nil))
    end
    return nil
  end
  local defs = {}
  local script = nil
  local i = 2
  while i <= #cmd do
    local a = tostring(cmd[i])
    if a == "-D" then
      local kv = tostring(cmd[i+1] or "")
      local k, v = kv:match("^([^=]+)=(.*)$")
      if k then defs[k] = v end
      i = i + 2
    elseif a:sub(1,2) == "-D" and a:find("=", 1, true) then
      local k, v = a:sub(3):match("^([^=]+)=(.*)$")
      if k then defs[k] = v end
      i = i + 1
    elseif a == "-P" then script = tostring(cmd[i+1] or ""); i = i + 2
    else i = i + 1 end
  end
  if not script or not file_exists(script) then return nil end
  local data = read_all(script)
  if not data then return nil end
  -- Unrecognised -P scripts fall through to the plain command
  -- emit (cfake runs them via its own -P at build time). No
  -- project-shaped special cases here.
  -- only handle the READ -> REPLACE* -> WRITE pattern (copy_csocket_cmd shape)
  local srcvar = data:match('file%(READ%s+"?%${?(%w+)}"?%s+(%w+)')
  local _ = srcvar
  local reads, replaces, writevar, writefile = {}, {}, nil, nil
  local function scan_qstr(s, pos)
    -- pos at opening '"': return unescaped content and pos after closing '"'
    local out, i = {}, pos + 1
    while i <= #s do
      local c = s:sub(i, i)
      if c == "\\" and i < #s then
        local n2 = s:sub(i+1, i+1)
        if n2 == '"' then out[#out+1] = '"'; i = i + 2
        elseif n2 == "\\" then out[#out+1] = "\\"; i = i + 2
        else out[#out+1] = c; i = i + 1 end
      elseif c == '"' then return table.concat(out), i + 1
      else out[#out+1] = c; i = i + 1 end
    end
    return table.concat(out), i
  end
  for stmt in data:gmatch("[^\n]+") do
    local sv, cv = stmt:match('file%(READ%s+"?%${?(%w+)}"?%s+(%w+)')
    if sv then reads[#reads+1] = {sv, cv} end
    if stmt:find("string%(REPLACE", 1) then
      local q1s = stmt:find('"', 1, true)
      if q1s then
        local from, p2 = scan_qstr(stmt, q1s)
        local q2s = stmt:find('"', p2, true)
        if q2s then
          local to, p3 = scan_qstr(stmt, q2s)
          local rest = stmt:sub(p3)
          local inv, outv = rest:match('^%s+(%w+)%s+"?%${(%w+)}"?')
          if inv then replaces[#replaces+1] = {from, to, inv, outv} end
        end
      end
    end
    local wv, wf = stmt:match('file%(WRITE%s+"?%${?(%w+)}"?%s+"?%${(%w+)}"?')
    if wv then writevar, writefile = wv, wf end
  end
  -- Trailing configure_file("${srcfile}" "${destfile}") script shape:
  -- translate to a sed pipeline over all -D definitions. git_info
  -- stays a plain substituted variable like every other -D.
  local cf_src, cf_dst = data:match('configure_file%(%s*"?%${(%w+)}"?%s+"?%${(%w+)}"?%s*%)')
  if cf_src and cf_dst and defs[cf_src] and defs[cf_dst] then
    if data:find("file%(READ", 1) then return nil end

    local function shq2(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
    local function esc2(s) return tostring(s):gsub("[#&]", function(c) return "\\" .. c end) end
    local tmp = defs[cf_dst] .. ".repltmp"
    local seds = {}
    local function add_sed(pat, repl)
      seds[#seds+1] = "-e " .. shq2("s#" .. pat .. "#" .. esc2(repl) .. "#g")
    end
    for _k, _v in pairs(defs) do
      add_sed("@" .. _k .. "@", _v)
      add_sed("$" .. "{" .. _k .. "}", _v)
    end
    return "sed " .. table.concat(seds, " ") .. " " .. shq2(defs[cf_src]) .. " > " .. shq2(tmp) .. " && mv " .. shq2(tmp) .. " " .. shq2(defs[cf_dst])
  end
  if #reads == 0 or not writevar then return nil end
  -- build a sed pipeline: one sed -e per REPLACE, input from first READ's source var
  local srcfile = defs[reads[1][1]]
  local dstfile = defs[writevar]
  if not srcfile or not dstfile then return nil end
  local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
  local sedargs = {}
  for _, r in ipairs(replaces) do
    local function esc_pat(s) return tostring(s):gsub("[#&]", function(c) return "\\" .. c end) end
    sedargs[#sedargs+1] = "-e 's#" .. esc_pat(r[1]) .. "#" .. esc_pat(r[2]) .. "#g'"
  end
  if #sedargs == 0 then return "cp -- " .. shq(srcfile) .. " " .. shq(dstfile) end
  return "sed " .. table.concat(sedargs, " ") .. " " .. shq(srcfile) .. " > " .. shq(dstfile)
end
function repl_emit_files(srcdir, builddir)
  srcdir = S._norm_abs(srcdir); builddir = S._norm_abs(builddir)
  CFAKE_SRCDIR = srcdir; CFAKE_BUILDDIR = builddir
  prof("emit-start")
  local R = CFAKE_RESULT
  local tc = R.tc or repl.toolchain()
  local prefix = R.get_var("CMAKE_INSTALL_PREFIX") or ""
  local function gv(n) return R.get_var(n) end
  local function export_has_config_targets(exname)
    local tns = {}
    for _, ex in ipairs(R.exports or {}) do
      if ex.name == exname then
        for _, tn in ipairs(ex.targets or {}) do tns[#tns+1] = tn end
      end
    end
    for _, rec in ipairs(R.installs or {}) do
      if rec.kind == "TARGETS" and rec.export == exname then
        for _, tn in ipairs(rec.targets or {}) do tns[#tns+1] = tn end
      end
    end
    for _, tn in ipairs(tns) do
      local t = targets[resolve_target(tn)]
      if t and t.type ~= "INTERFACE" and t.type ~= "INTERFACE_LIBRARY" then return true end
    end
    return false
  end
  if os.getenv("CFAKE_DEBUG_INSTALL") then for _i,_r in ipairs(R.installs or {}) do io.stderr:write("INSTALL kind="..tostring(_r.kind).." nfiles="..tostring(_r.files and #_r.files or 0).." ntgt="..tostring(_r.targets and #_r.targets or 0).." dest="..tostring(_r.destination).." export="..tostring(_r.export).."\n") end end
  -- ---------- config.mak ----------
  local cm = assert(io.open(builddir .. "/config.mak", "w"))
  if cm.setvbuf then cm:setvbuf("full", 1048576) end
  cm:write("# generated by cfake. Re-run cfake to change settings.\n")
  -- cache vars first (sorted for stability)
  local ckeys = {}
  for k in pairs(R.cache or {}) do ckeys[#ckeys+1] = k end
  table.sort(ckeys)
  for _, k in ipairs(ckeys) do
    if k:match("^[A-Za-z0-9_]+$") then cm:write(k .. "=" .. tostring(R.cache[k]) .. "\n") end
  end
  -- install dirs (scope)
  for _, k in ipairs({"CMAKE_INSTALL_PREFIX","CMAKE_INSTALL_BINDIR","CMAKE_INSTALL_SBINDIR","CMAKE_INSTALL_LIBEXECDIR",
    "CMAKE_INSTALL_INCLUDEDIR","CMAKE_INSTALL_LIBDIR","CMAKE_INSTALL_MANDIR","CMAKE_INSTALL_DOCDIR","CMAKE_INSTALL_SYSCONFDIR",
    "CMAKE_INSTALL_FULL_BINDIR","CMAKE_INSTALL_FULL_SBINDIR","CMAKE_INSTALL_FULL_LIBEXECDIR","CMAKE_INSTALL_FULL_INCLUDEDIR",
    "CMAKE_INSTALL_FULL_LIBDIR","CMAKE_INSTALL_FULL_MANDIR","CMAKE_INSTALL_FULL_DOCDIR","CMAKE_INSTALL_FULL_SYSCONFDIR",
    "CMAKE_INSTALL_FULL_LOCALSTATEDIR","CMAKE_BUILD_TYPE",
    "CMAKE_SYSTEM_NAME","CMAKE_SYSTEM_PROCESSOR","CMAKE_SYSTEM_VERSION","CMAKE_SYSTEM",
    "CMAKE_HOST_SYSTEM_NAME","CMAKE_HOST_SYSTEM_PROCESSOR","CMAKE_HOST_SYSTEM_VERSION","CMAKE_HOST_SYSTEM",
    "CMAKE_CROSSCOMPILING","UNIX","APPLE","WIN32","CYGWIN","MSYS","MINGW","CMAKE_DL_LIBS","CMAKE_THREAD_LIBS_INIT"}) do
    local v = gv(k)
    if v ~= nil then cm:write(k .. "=" .. tostring(v) .. "\n") end
  end
  cm:write("CFAKE_EXECUTABLE=" .. tostring(CFAKE_EXE_PATH or "cfake") .. "\n")
  cm:write("prefix=" .. prefix .. "\n")
  cm:write("CC=" .. (tc.CC or "cc") .. "\nCXX=" .. (tc.CXX or "c++") .. "\nHOSTCC=" .. (tc.HOSTCC or tc.CC or "cc") .. "\nHOSTCXX=" .. (tc.HOSTCXX or tc.CXX or "c++") .. "\n")
  -- User -DCMAKE_<LANG>_FLAGS=-std=... lives in cache_vars; the root
  -- scope seed holds the env value. get_var prefers the seed, so
  -- read the cache value explicitly and merge env + cache.
  -- The live scope value is authoritative: scripts append to
  -- CMAKE_<LANG>_FLAGS (mysql configure.cmake appends
  -- CMAKE_SHARED_LIBRARY_<LANG>_FLAGS when WITH_PIC). The cache
  -- entry only seeds the initial value. Prefer the scope value
  -- when it extends the cache value; fall back to cache, then env.
  local function _flags_with_env(envv, finalv)
    envv = envv or ""; finalv = finalv or ""
    if finalv == envv then return envv end
    if finalv:sub(1, #envv) == envv then return finalv end
    if envv == "" then return finalv end
    return envv .. " " .. finalv
  end
  local function _live_flags(key, envv)
    -- Live scope value = env seed + user -D merged by script reads.
    -- Script appends extend it. Cache holds the -D value only.
    -- Merge rule: env + live (live already starts with env-or-cache).
    -- Concretely: if live starts with cached, live wins (append case).
    -- If live starts with envv, env+rest wins. Otherwise join
    -- env, cached, live-unique tail. Empty live falls back to cache/env.
    local live = R.get_var(key) or ""
    local cached = (R.cache or {})[key] or ""
    envv = envv or ""
    if live == "" then
      if cached ~= "" then return _flags_with_env(envv, cached) end
      return envv
    end
    if cached ~= "" and live:sub(1, #cached) == cached then
      return _flags_with_env(envv, live)
    end
    -- live does not start with cache: script set it fresh (possibly
    -- from env seed + appends). env+live preserves both, with
    -- _flags_with_env deduping the shared prefix.
    return _flags_with_env(envv, live)
  end
  local _cflags_final = _live_flags("CMAKE_C_FLAGS", tc.CFLAGS or "")
  local _cxxflags_final = _live_flags("CMAKE_CXX_FLAGS", tc.CXXFLAGS or "")
  local _asmflags_final = R.get_var("CMAKE_ASM_FLAGS") or ""
    local _ldflags_final = _live_flags("CMAKE_EXE_LINKER_FLAGS", tc.LDFLAGS or "")
  -- Shared/module linker flags extend the exe flags in oracle link
  -- lines per target type; config.mak carries the exe set only.
  -- Target-type linker vars are appended at emit time below.
  cm:write("CPPFLAGS=" .. (tc.CPPFLAGS or "") .. "\nCFLAGS=" .. _flags_with_env(tc.CFLAGS or "", _cflags_final) .. "\nCXXFLAGS=" .. _flags_with_env(tc.CXXFLAGS or "", _cxxflags_final) .. "\nASMFLAGS=" .. _asmflags_final .. "\nLDFLAGS=" .. _flags_with_env(tc.LDFLAGS or "", _ldflags_final) .. "\n")
  cm:write("AR=" .. (tc.AR or "ar") .. "\nRANLIB=" .. (tc.RANLIB or "ranlib") .. "\nSTRIP=" .. (tc.STRIP or "strip") .. "\nCROSS_COMPILE=" .. (tc.CROSS_COMPILE or "") .. "\n")
  cm:write("CMAKE_SYSTEM_TRIPLET=" .. (tc.TARGET_TRIPLET or "") .. "\n")
  cm:write("CMAKE_HOST_SYSTEM_TRIPLET=" .. (tc.HOST_TRIPLET or "") .. "\n")
  if tc.TARGET_MACROS and tc.TARGET_MACROS ~= "" then
    cm:write("# target compiler predefined macros (CC):\n")
    for _ln in tc.TARGET_MACROS:gmatch("[^\n]+") do cm:write("# " .. _ln .. "\n") end
  end
  if tc.HOST_MACROS and tc.HOST_MACROS ~= "" then
    cm:write("# host compiler predefined macros (HOSTCC):\n")
    for _ln in tc.HOST_MACROS:gmatch("[^\n]+") do cm:write("# " .. _ln .. "\n") end
  end
  do
    local _pceff = S._pkg_effective_exe()
    if _pceff == "" then _pceff = tostring(tc.PKG_CONFIG or "") end
    cm:write("PKG_CONFIG=" .. _pceff .. "\n")
  end
  local pcd = os.getenv("PKG_CONFIG_LIBDIR"); if pcd then cm:write("PKG_CONFIG_LIBDIR=" .. pcd .. "\n") end
  local pcs = os.getenv("PKG_CONFIG_SYSROOT_DIR"); if pcs then cm:write("PKG_CONFIG_SYSROOT_DIR=" .. pcs .. "\n") end
  cm:write("CFAKE_SRCDIR=" .. rel_or_abs(builddir, srcdir) .. "\nCFAKE_BUILDDIR=.\n")
  do
    local _dl = (R.cache or {})["CFAKE_ALLOW_NETWORK"]
    if _dl == nil then _dl = os.getenv("CFAKE_ALLOW_NETWORK") end
    if _dl ~= nil and _dl ~= "" then cm:write("export CFAKE_ALLOW_NETWORK=" .. tostring(_dl) .. "\nCFAKE_ALLOW_NETWORK=" .. tostring(_dl) .. "\n") end
    local _nf = (R.cache or {})["CFAKE_FIND_BASIC"]
    if _nf == nil then _nf = os.getenv("CFAKE_FIND_BASIC") end
    if _nf ~= nil and _nf ~= "" then cm:write("export CFAKE_FIND_BASIC=" .. tostring(_nf) .. "\nCFAKE_FIND_BASIC=" .. tostring(_nf) .. "\n") end
    -- LUA_CPATH / LUA_PATH set at configure time must reach generator
    -- rules in nested sub-makes. GNU make does not propagate an env
    -- prefix variable (VAR=val make) into a sub-make recipe unless
    -- the variable is exported. config.mak is included by every
    -- generated Makefile, so an export line here carries the value
    -- into luajit generator invocations. Neovim recipe passes
    -- LUA_CPATH=/lib/lua/5.1/?.so;; to the top make only.
    local _lc = os.getenv("LUA_CPATH")
    if _lc ~= nil and _lc ~= "" then cm:write("export LUA_CPATH=" .. tostring(_lc) .. "\nLUA_CPATH=" .. tostring(_lc) .. "\n") end
    local _lp = os.getenv("LUA_PATH")
    if _lp ~= nil and _lp ~= "" then cm:write("export LUA_PATH=" .. tostring(_lp) .. "\nLUA_PATH=" .. tostring(_lp) .. "\n") end
  end
  if truthy((R.cache or {})["CMAKE_VERBOSE_MAKEFILE"]) then cm:write("VERBOSE=1\n") end
  cm:close()

  -- ---------- Makefile ----------
  local mk = assert(io.open(builddir .. "/Makefile", "w"))
  if mk.setvbuf then mk:setvbuf("full", 1048576) end
  local _mk_parts = {}
  local _mk_bytes = 0
  local _mk_total = 0
  local _mk_writes = 0
  local function mw(_s)
    if _s:sub(1, 1) == "\t" then _s = S._rewrite_abs_paths(_s, builddir, CFAKE_SRCDIR) end
    _mk_writes = _mk_writes + 1
    _mk_total = _mk_total + #_s
    _mk_parts[#_mk_parts+1] = _s
    _mk_bytes = _mk_bytes + #_s
    if _mk_bytes >= 1048576 then mk:write(table.concat(_mk_parts, "")); _mk_parts = {}; _mk_bytes = 0 end
  end
  local function mw_flush()
    if #_mk_parts > 0 then mk:write(table.concat(_mk_parts, "")); _mk_parts = {}; _mk_bytes = 0 end
  end
  local _ep_on = os.getenv("CFAKE_PROFILE") ~= nil
  local _ep_head, _ep_src, _ep_link, _ep_nsrc = 0, 0, 0, 0
  local _ep_read, _ep_tgt, _ep_hresolve, _ep_hclosure, _ep_own = 0, 0, 0, 0, 0
  mw("# generated by cfake. Standalone build file; never calls cfake.\n")
  mw("include config.mak\n\n")
  mw("V ?=\nQ := @\nifeq ($(V),1)\nQ :=\nendif\nECHO := @echo\n\n")
  local _ph = ".PHONY: all clean test check preinstall"
  if #(R.installs or {}) > 0 then _ph = _ph .. " install" end
  mw(_ph .. "\n\n")
  -- exported compile commands (best effort)
  local cc_json = nil
  if truthy(gv("CMAKE_EXPORT_COMPILE_COMMANDS")) then cc_json = assert(io.open(builddir .. "/compile_commands.json", "w")); if cc_json.setvbuf then cc_json:setvbuf("full", 1048576) end; cc_json:write("[\n") end
  local cc_first = true
  local function cc_entry(t, obj, src)
    if not cc_json then return end
    local host = host_of_target(t)
    local comp = host and (t.lang == "CXX" and (tc.HOSTCXX or "c++") or (tc.HOSTCC or "cc")) or (t.lang == "CXX" and (tc.CXX or "c++") or (tc.CC or "cc"))
    if not cc_first then cc_json:write(",\n") end
    cc_first = false
    cc_json:write('{"directory":"' .. builddir .. '","file":"' .. src .. '","command":"' .. comp .. ' -c ' .. src .. ' -o ' .. obj .. '"}')
  end

  -- helper: absolute source path for a target source entry
  local _sa_calls, _sa_gen, _sa_exists = 0, 0, 0
  local _src_gen_global, _src_gen_bname = nil, nil
  local function _src_abs_raw(t, s)
    _sa_calls = _sa_calls + 1
    s = tostring(s)
    if s:sub(1,1) == "/" then return s end
    local c1 = t.dir_src .. "/" .. s
    local c2 = t.dir_bin .. "/" .. s
    -- generated sources (custom-command outputs) live in the binary dir even
    -- before they exist; prefer c2 when either candidate is a known output
    local _gen = _src_gen_global
    if not _gen then
      _sa_gen = _sa_gen + 1
      _gen = {}
      local _gen_by_bname = {}
      for _, _c in ipairs(R.customs or {}) do
        if _c.kind == "output" then for _, _o in ipairs(_c.outputs or {}) do _gen[tostring(_o)] = true end end
        if _c.kind == "target" then for _, _o in ipairs(_c.byproducts or {}) do local _oo = tostring(_o); if _oo:sub(1,1) ~= "/" then _oo = (_c.dir and _c.dir.bin or builddir) .. "/" .. _oo end; _gen[_oo] = true end end
      end
      for _g in pairs(_gen) do
        if _g:sub(1, #builddir) == builddir then
          local _bn = basename(_g)
          if _gen_by_bname[_bn] == nil then _gen_by_bname[_bn] = _g end
        end
      end
      _src_gen_global = _gen
      _src_gen_bname = _gen_by_bname
    end
    if _gen[c2] or _gen[s] then return c2 end
    -- byproduct sources: c2 relative to builddir may match a byproduct
    -- recorded as absolute or builddir-relative. Basename index above
    -- answers in O(1) instead of scanning the whole pool per source.
    if _src_gen_bname[basename(s)] then return builddir .. "/" .. s:gsub("^%.%/", "") end
    _sa_exists = _sa_exists + 2
    if file_exists(c1) then return c1 end
    if file_exists(c2) then return c2 end
    -- generated or not-yet-created: prefer build dir if under binary pattern, else source
    if s:find("^extern") then return s end
    return c1
  end
  -- Lexical path normalization for dedupe keys: collapse //, ./, ../
  -- without touching the filesystem. Two spellings of one file must
  -- share a key (intel-media-driver lists agnostic/../media_driver_next
  -- and media_driver_next/... for the same sources).
  local function _norm_path_key(_p)
    local _parts = {}
    for _c in tostring(_p):gmatch("[^/]+") do
      if _c == ".." then if #_parts > 0 then _parts[#_parts] = nil end
      elseif _c ~= "." then _parts[#_parts+1] = _c end
    end
    local _pre = tostring(_p):sub(1,1) == "/" and "/" or ""
    return _pre .. table.concat(_parts, "/")
  end
  local function src_abs(t, s)
    local _key = tostring(s)
    local _cache = t._src_abs_cache
    if _cache == nil then _cache = {}; t._src_abs_cache = _cache end
    local _hit = _cache[_key]
    if _hit ~= nil then return _hit end
    local _res = _src_abs_raw(t, s)
    _cache[_key] = _res
    return _res
  end
  local function obj_rel(t, src)
    local _oc = t._objrel_cache
    if _oc then local _ov = _oc[tostring(src)]; if _ov ~= nil then return _ov end end
    local a = src_abs(t, src)
    local rel
    if a:sub(1, #t.dir_bin + 1) == t.dir_bin .. "/" then rel = a:sub(#t.dir_bin + 2)
    elseif a:sub(1, #t.dir_src + 1) == t.dir_src .. "/" then rel = a:sub(#t.dir_src + 2)
    elseif a:sub(1, #builddir + 1) == builddir .. "/" then
      -- Generated source elsewhere in the build tree: CMake places the
      -- object path relative to this target's binary dir (e.g. generated
      -- build/sql/foo.cc in libmysqld -> __/sql/foo.cc.o).
      local _pa, _pb = {}, {}
      for _c in a:gmatch("[^/]+") do _pa[#_pa+1] = _c end
      for _c in t.dir_bin:gmatch("[^/]+") do _pb[#_pb+1] = _c end
      local _n = 0
      while _n < #_pa and _n < #_pb and _pa[_n+1] == _pb[_n+1] do _n = _n + 1 end
      local _rel = {}
      for _i = _n + 1, #_pb do _rel[#_rel+1] = ".." end
      for _i = _n + 1, #_pa do _rel[#_rel+1] = _pa[_i] end
      rel = table.concat(_rel, "/")
    else
      -- Source outside the target dir: CMake keeps leading .. components and
      -- encodes each as __ in the object subdirectory.
      local _pa, _pb = {}, {}
      for _c in a:gmatch("[^/]+") do _pa[#_pa+1] = _c end
      for _c in t.dir_src:gmatch("[^/]+") do _pb[#_pb+1] = _c end
      local _n = 0
      while _n < #_pa and _n < #_pb and _pa[_n+1] == _pb[_n+1] do _n = _n + 1 end
      local _rel = {}
      for _i = _n + 1, #_pb do _rel[#_rel+1] = ".." end
      for _i = _n + 1, #_pa do _rel[#_rel+1] = _pa[_i] end
      rel = table.concat(_rel, "/")
    end
    -- Lexically collapse non-leading .. and map remaining .. to __,
    -- matching CMake object directory naming.
    do
      local _rp = {}
      for _c in rel:gmatch("[^/]+") do
        if _c == ".." then
          if #_rp > 0 and _rp[#_rp] ~= ".." then _rp[#_rp] = nil
          else _rp[#_rp+1] = ".." end
        elseif _c ~= "." then _rp[#_rp+1] = _c end
      end
      for _i, _c in ipairs(_rp) do
        if _c == ".." then _rp[_i] = "__" end
      end
      rel = table.concat(_rp, "/")
    end
    do
      local _ext = rel:match("%.[^./]+$")
      if _ext then
        local _low = _ext:lower()
        local _lang = nil
        if _ext == ".C" or _low == ".cpp" or _low == ".cxx" or _low == ".cc" or _low == ".c++" then _lang = "CXX"
        elseif _low == ".c" then _lang = "C"
        elseif _low == ".s" or _low == ".asm" then _lang = "ASM" end
        if _lang then
          local _rv = get_var("CMAKE_" .. _lang .. "_OUTPUT_EXTENSION_REPLACE")
          local _replace = false
          if _rv ~= nil and tostring(_rv) ~= "" then _replace = truthy(_rv)
          elseif S._min_version then
            local _ma, _mi = tostring(S._min_version):match("^(%d+)%.(%d+)")
            if _ma and (tonumber(_ma) < 2 or (tonumber(_ma) == 2 and tonumber(_mi) < 6)) then _replace = true end
          end
          if _replace then rel = rel:sub(1, #rel - #_ext) end
        end
      end
    end
    local suffix = host_of_target(t) and ".host.o" or ".o"
    local base = rel_or_abs(builddir, t.dir_bin)
    if base == "." then base = "" end
    local mid = host_of_target(t) and (t.name .. ".host.dir") or (t.name .. ".dir")
    local _res
    if rel:sub(1, 11) == "CMakeFiles/" then
      if base == "" then _res = rel .. suffix else _res = base .. "/" .. rel .. suffix end
    elseif base == "" then _res = "CMakeFiles/" .. mid .. "/" .. rel .. suffix
    else _res = base .. "/CMakeFiles/" .. mid .. "/" .. rel .. suffix end
    if not _oc then _oc = {}; t._objrel_cache = _oc end
    _oc[tostring(src)] = _res
    return _res
  end
  -- collect per-target objects
  local real_targets = {}
  for _, name in ipairs(R.target_order or {}) do
    local t = targets[resolve_target(name)]
    if t and not t.imported and t.type ~= "INTERFACE" and t.type ~= "ALIAS" then real_targets[#real_targets+1] = t end
  end
  local _post_stamps = {}
  local _post_all = {}
  do
    local _phase_counts = {}
    for _, c in ipairs(R.customs or {}) do
      if c.kind == "target_phase" and targets[resolve_target(c.target)] then
        local _rt = resolve_target(c.target)
        local _rtgt = targets[_rt]
        _phase_counts[_rt] = (_phase_counts[_rt] or 0) + 1
        _post_stamps[_rt] = _post_stamps[_rt] or {}
        _post_stamps[_rt][#_post_stamps[_rt]+1] = "POST_" .. _rt .. "_" .. _phase_counts[_rt]
        if not truthy(_rtgt.props.EXCLUDE_FROM_ALL) then
          _post_all[#_post_all+1] = "POST_" .. _rt .. "_" .. _phase_counts[_rt]
        end
      end
    end
  end
  -- Resolve a relative --install path from a POST_BUILD cwd to an
  -- absolute path. Oracle semantics: the path is relative to cwd.
  -- cfake POST stamps run with cwd = target binary dir, which for
  -- nested targets makes ".." wrong for the top-level Makefile.
  -- A .. chain that still points inside the build tree is kept
  -- relative only if it lands on the top dir; otherwise it is
  -- rewritten to the top dir so make finds the install target.
  local function _fix_install_path(_p, _base)
    if _p:sub(1,1) == "/" or _p == "" then return _p end
    local _segs = {}
    for _s in _p:gmatch("[^/]+") do _segs[#_segs+1] = _s end
    if #_segs == 0 then return _p end
    -- count leading .. segments
    local _nup = 0
    for _, _s in ipairs(_segs) do if _s == ".." then _nup = _nup + 1 else break end end
    if _nup == 0 then return _p end
    -- walk up from _base by _nup; if result is top build dir, rewrite
    local _parts = {}
    for _s in tostring(_base):gmatch("[^/]+") do _parts[#_parts+1] = _s end
    local _top = {}
    for _s in tostring(CFAKE_BUILDDIR):gmatch("[^/]+") do _top[#_top+1] = _s end
    local _walk = {}
    for _i, _v in ipairs(_parts) do _walk[_i] = _v end
    for _u = 1, _nup do _walk[#_walk] = nil end
    local _eq = #_walk == #_top
    if _eq then for _i = 1, #_top do if _walk[_i] ~= _top[_i] then _eq = false break end end end
    if _eq then
      local _tail = {}
      for _i = _nup + 1, #_segs do _tail[#_tail+1] = _segs[_i] end
      if #_tail == 0 then return CFAKE_BUILDDIR end
      return CFAKE_BUILDDIR .. "/" .. table.concat(_tail, "/")
    end
    -- Not the top dir: the relative path points at a subdirectory
    -- that has no Makefile (parent of a nested target binary dir).
    -- Oracle resolves it against cwd and finds nothing there either
    -- unless it is the top. Retarget a pure .. chain to the top dir
    -- so install works; keep trailing components.
    local _allup = true
    for _, _s in ipairs(_segs) do if _s ~= ".." and _s ~= "." then _allup = false break end end
    if _allup then return CFAKE_BUILDDIR end
    return _p
  end
  -- POST_STAMPS must be defined before all: is read. Make expands rule
  -- prerequisites when the rule is read, so a later := leaves all: empty.
  if #_post_all > 0 then mw("POST_STAMPS := " .. table.concat(_post_all, " ") .. "\n\n") end
  -- all: line
  mw("all:")
  for _, t in ipairs(real_targets) do
    if not truthy(t.props.EXCLUDE_FROM_ALL) then
      if t.type == "OBJECT" then
        mw(" " .. shell_quote(t.name))
      else
        mw(" " .. shell_quote(target_out_rel(t)))
      end
    end
  end
  -- CMake builds INTERFACE targets that own private sources in the
  -- default all target; generated sources attached this way (Qt .pc
  -- files via target_sources) must be produced before install.
  for _, _iname in ipairs(R.target_order or {}) do
    local _it = targets[resolve_target(_iname)]
    if _it and not _it.imported and _it.type == "INTERFACE"
       and not _it.name:find(":", 1, true) and not _it.name:find("%%", 1, true)
       and not truthy(_it.props.EXCLUDE_FROM_ALL)
       and #(_it.sources or {}) > 0 then
      mw(" " .. _it.name)
    end
  end
  for _, c in ipairs(R.customs or {}) do if c.kind == "target" and c.all then mw(" " .. c.name) end end
  if #_post_all > 0 then mw(" " .. table.concat(_post_all, " ")) end
  mw("\n\n")
  -- AUTOGEN timestamp rules: Qt metatype extraction depends on
  -- <target>_autogen/timestamp. Emit a touch rule per real target
  -- with AUTOMOC on (global or per-target) so the prerequisite
  -- resolves. The file is a pure ordering stamp.
  for _, t in ipairs(real_targets) do
    local _use_automoc = false
    if truthy(R.get_var("CMAKE_AUTOMOC")) then _use_automoc = true end
    if t.props.AUTOMOC ~= nil and truthy(t.props.AUTOMOC) then _use_automoc = true end
    if t.props.AUTOMOC ~= nil and not truthy(t.props.AUTOMOC) then _use_automoc = false end
    if _use_automoc and t.type ~= "INTERFACE" then
      local _adir = t.props.AUTOGEN_BUILD_DIR
      if _adir == nil or _adir == "" then _adir = t.dir_bin .. "/" .. t.name .. "_autogen" end
      if _adir:sub(1,1) ~= "/" then _adir = CFAKE_BUILDDIR .. "/" .. _adir end
      local _ts = S._rel_join(rel_or_abs(CFAKE_BUILDDIR, _adir), "timestamp")
      mw(_ts .. ":\n")
      mw("\t$(Q)mkdir -p " .. dirname(_ts) .. " && touch -- '" .. _ts:gsub("'", "'\\''") .. "'\n\n")
    end
  end
  local function _target_automoc_on(t)
    if t.props.AUTOMOC ~= nil then return truthy(t.props.AUTOMOC) end
    return truthy(R.get_var("CMAKE_AUTOMOC"))
  end
  -- AUTOMOC/AUTOUIC/AUTORCC honour per-source skip properties.
  -- SKIP_AUTOGEN covers all three; each tool also has its own property
  -- (Qt's generated .qt/rcc/*.qrc files set SKIP_AUTOGEN so the rcc rule
  -- there produces the object instead of AUTORCC compiling a second one).
  local function _source_skip_autogen(t, s, prop)
    local _spmap = R.source_props or {}
    local _sa = src_abs(t, s)
    local _cands = {}
    local function _add(_k)
      if _k == nil or _k == "" then return end
      for _, _x in ipairs(_cands) do if _x == _k then return end end
      _cands[#_cands + 1] = _k
    end
    if S._source_prop_key then _add(S._source_prop_key(_sa)) end
    if S._norm_abs then _add(S._norm_abs(_sa)); _add(S._norm_abs(_norm_path_key(_sa))) end
    _add(_norm_path_key(_sa)); _add(_sa)
    _add(_norm_path_key(tostring(s))); _add(tostring(s))
    for _, _c in ipairs(_cands) do
      local _p = _spmap[_c]
      if _p then
        if _p.SKIP_AUTOGEN ~= nil and truthy(_p.SKIP_AUTOGEN) then return true end
        if prop and _p[prop] ~= nil and truthy(_p[prop]) then return true end
      end
    end
    return false
  end
  -- AUTOMOC pre-scan: append moc_<header>.cpp sources (rules emitted per-target below)
  for _, t in ipairs(real_targets) do
    if _target_automoc_on(t) then
      local _seen_hdr2 = {}
      local _added = {}
      -- Headers listed directly as target sources must be mocced
      -- even when no .cpp includes them (clickable-label.hpp in
      -- OBS, reached only via generated ui_*.h). Oracle AUTOMOC
      -- processes listed headers. Scan them first.
      for _, s in ipairs(t.sources or {}) do
        local _cls = classify_source(s)
        if _cls == "HEADER" and not _source_skip_autogen(t, s, "SKIP_AUTOMOC") then
          local _hp = src_abs(t, s)
          local _hd = read_all(_hp)
          if _hd and (_hd:find("Q_OBJECT", 1, true) or _hd:find("Q_GADGET", 1, true)) then
            local _stem2 = stem_of(basename(_hp))
            if not _seen_hdr2["moc:" .. _stem2] then
              _seen_hdr2["moc:" .. _stem2] = true
              _added[#_added+1] = {header = _hp, stem = _stem2}
            end
          end
          _seen_hdr2[basename(_hp)] = true
        end
      end
      for _, s in ipairs(t.sources or {}) do
        if (classify_source(s) == "CXX" or classify_source(s) == "C") and not _source_skip_autogen(t, s, "SKIP_AUTOMOC") then
          local sp = src_abs(t, s)
          local data = read_all(sp)
          if data then
            -- Strip preprocessor-guarded include blocks for foreign
            -- platforms: oracle AUTOMOC preprocessing respects
            -- #ifdef __APPLE__ / _WIN32 guards via compiler
            -- preprocessing. cfake regex scan must skip includes
            -- inside such blocks or it mocs macOS-only headers on
            -- Linux (window-permissions.hpp) and fails.
            do
              local _lines = {}
              local _skip_depth = 0
              for _ln in (data .. "\n"):gmatch("([^\n]*)\n") do
                local _cond = _ln:match("^%s*#%s*(ifdef)%s+(%S+)") or _ln:match("^%s*#%s*(ifndef)%s+(%S+)")
                local _kw, _sym = _ln:match("^%s*#%s*(ifdef)%s+(%S+)"), _ln:match("^%s*#%s*(ifdef)%s+(%S+)")
                -- simpler: detect guard lines explicitly
                local _guard = nil
                if _ln:match("^%s*#%s*ifdef%s+__APPLE__") or _ln:match("^%s*#%s*ifdef%s+_WIN32") or _ln:match("^%s*#%s*ifdef%s+WIN32") or _ln:match("^%s*#%s*ifdef%s+Q_OS_MAC") or _ln:match("^%s*#%s*ifdef%s+Q_OS_OSX") or _ln:match("^%s*#%s*ifdef%s+Q_OS_WIN") or _ln:match("^%s*#%s*ifdef%s+Q_OS_WIN32") then _guard = "skip" end
                if _ln:match("^%s*#%s*endif") then
                  if _skip_depth > 0 then _skip_depth = _skip_depth - 1 end
                elseif _guard == "skip" then
                  _skip_depth = _skip_depth + 1
                elseif _skip_depth == 0 then
                  _lines[#_lines+1] = _ln
                end
                if _guard == "skip" then
                  -- guard line itself not emitted; depth already bumped
                end
              end
              data = table.concat(_lines, "\n")
            end
            -- Breadth-first over header includes: oracle AUTOMOC
            -- follows includes transitively (balance-slider.hpp is
            -- included only from adv-audio-control.hpp). Track a
            -- worklist of (file, data) pairs starting at the source.
            -- Oracle AUTOMOC mocs only headers belonging to this
            -- target: headers reached via the target source dir,
            -- its own subdirs, or its include dirs that lie inside
            -- the target source tree. Headers from linked targets
            -- (drawpile shared/server/*.h reached from srvlib via
            -- ../shared/...) belong to the linked target; moccing
            -- them here duplicates symbols at link time.
            local _wl = {{f = sp, d = data}}
            local _wseen = {[sp] = true}
            while #_wl > 0 do
              local _cur = table.remove(_wl, 1)
              for _inc in _cur.d:gmatch('#include%s*"([^"]+)"') do
                if (_inc:sub(-2) == ".h" or _inc:sub(-4) == ".hpp" or _inc:sub(-3) == ".hh" or _inc:sub(-4) == ".hxx") and not _seen_hdr2[_inc] then
                  _seen_hdr2[_inc] = true
                  -- Resolve like the compiler: directory of the
                  -- including file first, then the target source
                  -- dir and binary dir (drawpile includes
                  -- "dialogs/foo.h" from dialogs/foo.cpp via the
                  -- desktop include dir), then target include
                  -- directories. A wrong-directory-only probe
                  -- misses those headers and skips their moc.
                  local _hpath = dirname(_cur.f) .. "/" .. _inc
                  local _hdata = read_all(_hpath)
                  if not _hdata then
                    for _, _cand in ipairs({t.dir_src .. "/" .. _inc, t.dir_bin .. "/" .. _inc}) do
                      _hdata = read_all(_cand)
                      if _hdata then _hpath = _cand; break end
                    end
                  end
                  if not _hdata then
                    local _incs = {}
                    for _, _x in ipairs(t.includes_pub or {}) do _incs[#_incs+1] = tostring(_x) end
                    for _, _x in ipairs(t.includes_priv or {}) do _incs[#_incs+1] = tostring(_x) end
                    for _, _x in ipairs(t.includes_sys or {}) do _incs[#_incs+1] = tostring(_x) end
                    for _, _d in ipairs(dir_stack) do
                      for _, _x in ipairs(_d.includes or {}) do _incs[#_incs+1] = tostring(_x) end
                    end
                    for _, _base in ipairs(_incs) do
                      local _cand = _base .. "/" .. _inc
                      _hdata = read_all(_cand)
                      if _hdata then _hpath = _cand; break end
                    end
                  end
                  if _hdata then
                    -- belongs-to-target gate: resolved header must
                    -- lie under the target source dir after lexical
                    -- normalisation (.. collapsed). The raw path
                    -- src/client/../shared/... starts with the
                    -- target prefix textually but escapes it once
                    -- normalised; those headers belong to the
                    -- linked target (drawpilenet), not this one.
                    local _npath = _hpath:gsub("//+", "/")
                    do
                      local _parts = {}
                      for _c in _npath:gmatch("[^/]+") do
                        if _c == ".." then if #_parts > 0 then _parts[#_parts] = nil end
                        elseif _c ~= "." then _parts[#_parts+1] = _c end
                      end
                      _npath = (_hpath:sub(1,1) == "/" and "/" or "") .. table.concat(_parts, "/")
                    end
                    local _belongs = _npath == t.dir_src or _npath:sub(1, #t.dir_src + 1) == t.dir_src .. "/"
                    if _belongs and (_hdata:find("Q_OBJECT", 1, true) or _hdata:find("Q_GADGET", 1, true)) then
                      local _stem = stem_of(basename(_inc))
                      if not _seen_hdr2["moc:" .. _stem] then
                        _seen_hdr2["moc:" .. _stem] = true
                        _added[#_added+1] = {header = _hpath, stem = _stem}
                      end
                    end
                    if not _wseen[_hpath] then
                      _wseen[_hpath] = true
                      _wl[#_wl+1] = {f = _hpath, d = _hdata}
                    end
                  end
                end
              end
            end
          end
        end
      end
      t._automoc_headers = _added
      do
        local _has_cxx = false
        for _, _sx in ipairs(t.sources or {}) do if classify_source(_sx) == "CXX" then _has_cxx = true; break end end
        local _has_moc = (tostring(R.get_var("QT_MOC_EXECUTABLE") or "") ~= "")
        if not _has_moc then
          for _, _mn in ipairs({"Qt5::moc", "Qt6::moc", "Qt::moc", "Qt4::moc"}) do
            if targets[resolve_target(_mn)] then _has_moc = true; break end
          end
        end
        if _has_cxx and (#_added > 0 or _has_moc) then
          local _autogen_dir = t.props.AUTOGEN_BUILD_DIR
          if _autogen_dir == nil or _autogen_dir == "" then _autogen_dir = t.dir_bin .. "/" .. t.name .. "_autogen"
          elseif tostring(_autogen_dir):sub(1,1) ~= "/" then _autogen_dir = CFAKE_BUILDDIR .. "/" .. tostring(_autogen_dir) end
          t._autogen_dir = _autogen_dir
          t._mocs_unity = _autogen_dir .. "/mocs_compilation.cpp"
          t.sources[#t.sources+1] = t._mocs_unity
        end
      end
    end
  end
  -- AUTOMOC .moc-include scan: #include "<base>.moc" / <base>.moc in sources
  for _, t in ipairs(real_targets) do
    if _target_automoc_on(t) then
      local _mocincs = {}
      for _, s in ipairs(t.sources or {}) do
        if (classify_source(s) == "CXX" or classify_source(s) == "C") and not _source_skip_autogen(t, s, "SKIP_AUTOMOC") then
          local sp = src_abs(t, s)
          local data = read_all(sp)
          if data then
            local base = stem_of(basename(sp))
            if data:find(base .. ".moc", 1, true) then
              local _mocout = S._rel_join(rel_or_abs(CFAKE_BUILDDIR, t.dir_bin), t.name .. "_autogen/include/" .. base .. ".moc")
              _mocincs[#_mocincs+1] = {out = _mocout, src = sp}
            end
          end
        end
      end
      t._automoc_includes = _mocincs
    end
  end
  -- AUTOUIC scan: generate ui_<name>.h for .ui sources of AUTOUIC targets.
  -- Upstream: CMAKE_AUTOMOC implies AUTOUIC and AUTORCC (AUTOGEN).
  -- Drawpile sets only CMAKE_AUTOMOC and lists .ui files; oracle
  -- generates ui_*.h via uic. Treat AUTOMOC-on as AUTOUIC-on unless
  -- AUTOUIC is explicitly OFF (target prop or CMAKE_AUTOUIC=OFF var).
  for _, t in ipairs(real_targets) do
    local _autouic_on = false
    if t.props.AUTOUIC ~= nil then _autouic_on = truthy(t.props.AUTOUIC)
    elseif R.get_var("CMAKE_AUTOUIC") ~= nil and R.get_var("CMAKE_AUTOUIC") ~= "" then _autouic_on = truthy(R.get_var("CMAKE_AUTOUIC"))
    elseif _target_automoc_on(t) then _autouic_on = true end
    if _autouic_on then
      local uic_bin = nil
      do
        local _v6 = targets["Qt6::uic"]
        local _v5 = targets["Qt5::uic"]
        local _tt = _v6 or _v5
        if _tt then
          local _loc = _tt.props.IMPORTED_LOCATION or ""
          if _loc == "" then for _k, _v in pairs(_tt.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then _loc = _v; break end end end
          -- Sabotage Qt5 config files compute _IMPORT_PREFIX="//"
          -- style prefixes (//bin/uic5, //lib/...). file_exists
          -- must see through the doubled slash: collapse "//" to
          -- "/" for the probe (kernel resolves both, Lua io may not).
          local _loc_probe = _loc:gsub("^//+", "/")
          if _loc ~= "" and file_exists(_loc_probe) then uic_bin = _loc_probe end
        end
        if not uic_bin then
          -- Qt Core sibling: <prefix>/lib/libQt5Core.so -> <prefix>/bin/uic,
          -- <prefix>/libexec/uic. Sabotage payloads are root-linked, so
          -- also probe fixed /opt/qt*/bin and /bin (existence only).
          local _qc = targets["Qt6::Core"] or targets["Qt5::Core"] or targets["Qt6::Widgets"] or targets["Qt5::Widgets"] or targets["Qt4::QtCore"]
          if _qc then
            local _qloc = _qc.props.IMPORTED_LOCATION or ""
            if _qloc == "" then for _k, _v in pairs(_qc.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then _qloc = _v; break end end end
            if _qloc ~= "" then
              local _bindir = dirname(dirname(_qloc))
              for _, _cand in ipairs({_bindir .. "/bin/uic", _bindir .. "/libexec/uic", _bindir .. "/bin/uic5", _bindir .. "/bin/uic6"}) do
                if file_exists(_cand) then uic_bin = _cand; break end
              end
            end
          end
        end
        if not uic_bin then
          for _, _cand in ipairs({"/usr/libexec/uic", "/usr/lib/qt6/libexec/uic", "/usr/bin/uic", "/usr/bin/uic5", "/usr/bin/uic6", "/bin/uic", "/bin/uic5", "/bin/uic6", "/opt/qt5/bin/uic", "/opt/qt5/bin/uic5", "/opt/qt6/bin/uic", "/opt/qt6/bin/uic6", "/opt/qt4/bin/uic", "/opt/qt4/bin/uic4"}) do
            if file_exists(_cand) then uic_bin = _cand; break end
          end
        end
        if not uic_bin then
          local _o, _rc = repl.execute({"sh", "-c", "command -v uic 2>/dev/null || command -v uic5 2>/dev/null || command -v uic6 2>/dev/null || true"})
          _o = (_o or ""):gsub("%s+$", "")
          if _rc == 0 and _o ~= "" then uic_bin = _o end
        end
        if not uic_bin then uic_bin = "uic" end
      end
      local search_paths = {}
      if t.props.AUTOUIC_SEARCH_PATHS then
        for _, _p in ipairs(list_of(t.props.AUTOUIC_SEARCH_PATHS)) do
          local _pp = tostring(_p)
          if _pp:sub(1,1) ~= "/" then _pp = t.dir_src .. "/" .. _pp end
          search_paths[#search_paths+1] = _pp
        end
      end
      local _autogen_dir = t.props.AUTOGEN_BUILD_DIR
      if _autogen_dir == nil or _autogen_dir == "" then
        _autogen_dir = t.dir_bin .. "/" .. t.name .. "_autogen"
      elseif tostring(_autogen_dir):sub(1,1) ~= "/" then
        _autogen_dir = CFAKE_BUILDDIR .. "/" .. tostring(_autogen_dir)
      else
        _autogen_dir = tostring(_autogen_dir)
      end
      t._autogen_dir = t._autogen_dir or _autogen_dir
      local seen_ui = {}
      local function _add_ui(_ui_abs)
        if _source_skip_autogen(t, _ui_abs, "SKIP_AUTOUIC") then return end
        local _stem = stem_of(basename(_ui_abs))
        local _out = _autogen_dir .. "/include/ui_" .. _stem .. ".h"
        if seen_ui[_out] then return end
        seen_ui[_out] = true
        local _cmd = {uic_bin, "-o", _out, _ui_abs}
        R.customs[#R.customs+1] = {kind = "output", outputs = {_out}, byproducts = {}, depends = {_ui_abs}, command = _cmd, segments = {_cmd}, dir = t._dir_rec, workdir = nil, comment = nil}
        t._autouic_out = t._autouic_out or {}
        t._autouic_out[#t._autouic_out+1] = _out
      end
      for _, s in ipairs(t.sources or {}) do
        if tostring(s):match("%.ui$") and not _source_skip_autogen(t, s, "SKIP_AUTOUIC") then
          local _sa = tostring(s)
          if _sa:sub(1,1) ~= "/" then _sa = t.dir_src .. "/" .. _sa end
          _add_ui(_sa)
        end
      end
      for _, _sp in ipairs(search_paths) do
        for _, _f in ipairs(ls_glob(_sp .. "/*.ui")) do if _f ~= "" then _add_ui(_f) end end
      end
    end
  end
  -- AUTORCC scan: generate qrc_<name>.cpp for .qrc sources of AUTORCC targets.
  local function _autogen_dir_for(t)
    local _adir = t.props.AUTOGEN_BUILD_DIR
    if _adir == nil or _adir == "" then
      _adir = t.dir_bin .. "/" .. t.name .. "_autogen"
    elseif tostring(_adir):sub(1,1) ~= "/" then
      _adir = CFAKE_BUILDDIR .. "/" .. tostring(_adir)
    else
      _adir = tostring(_adir)
    end
    t._autogen_dir = t._autogen_dir or _adir
    return _adir
  end
  local function _autogen_b32_10(_str)
    local _hex = repl.hash("sha256", _str)
    local _alpha = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
    local _out, _acc, _nbits = {}, 0, 0
    for _i = 1, #_hex, 2 do
      _acc = _acc * 256 + (tonumber(_hex:sub(_i, _i + 1), 16) or 0)
      _nbits = _nbits + 8
      while _nbits >= 5 and #_out < 10 do
        _nbits = _nbits - 5
        local _pow = 2 ^ _nbits
        local _ix = math.floor(_acc / _pow) % 32
        _out[#_out + 1] = _alpha:sub(_ix + 1, _ix + 1)
        _acc = _acc % _pow
      end
      if #_out >= 10 then break end
    end
    return table.concat(_out)
  end
  local function _autogen_path_checksum(t, _file)
    local function _real(p)
      p = tostring(p or "")
      if p == "" then return "" end
      if S._norm_abs then p = S._norm_abs(p) end
      if S._realpath_cached then
        local _r = S._realpath_cached(p)
        if _r and _r ~= "" then return _r end
      end
      return p
    end
    local _file_real = _real(_file)
    local _parents = {
      {"CurrentSource", t.dir_src},
      {"CurrentBinary", t.dir_bin},
      {"ProjectSource", R.get_var("CMAKE_SOURCE_DIR") or CFAKE_SRCDIR or ""},
      {"ProjectBinary", R.get_var("CMAKE_BINARY_DIR") or CFAKE_BUILDDIR or ""},
    }
    local _seed, _parent = nil, nil
    for _, _p in ipairs(_parents) do
      local _pd = _real(_p[2])
      if _pd ~= "" and (_file_real == _pd or _file_real:sub(1, #_pd + 1) == _pd .. "/") then
        _seed = _p[1]; _parent = _pd; break
      end
    end
    if not _seed then
      _seed = "FileSystemRoot"
      _parent = _file_real:match("^(/)") or ""
    end
    local _filedir = _file_real:match("^(.*)/[^/]+$") or "/"
    local _rel = ""
    if _filedir == _parent then
      _rel = ""
    elseif _parent == "/" then
      _rel = _filedir:sub(2)
    elseif _filedir:sub(1, #_parent + 1) == _parent .. "/" then
      _rel = _filedir:sub(#_parent + 2)
    elseif S._rel_between then
      _rel = S._rel_between(_parent, _filedir)
      if _rel == "." then _rel = "" end
    end
    return _autogen_b32_10(_seed .. _rel)
  end
  for _, t in ipairs(real_targets) do
    local _autorcc_on = false
    if t.props.AUTORCC ~= nil then _autorcc_on = truthy(t.props.AUTORCC)
    elseif R.get_var("CMAKE_AUTORCC") ~= nil and R.get_var("CMAKE_AUTORCC") ~= "" then _autorcc_on = truthy(R.get_var("CMAKE_AUTORCC"))
    elseif _target_automoc_on(t) then _autorcc_on = true end
    if _autorcc_on then
      local _seen_qrc = {}
      for _, s in ipairs(t.sources or {}) do
        if tostring(s):match("%.qrc$") and not _source_skip_autogen(t, s, "SKIP_AUTORCC") then
          local _sa = tostring(s)
          if _sa:sub(1,1) ~= "/" then _sa = t.dir_src .. "/" .. _sa end
          if not _seen_qrc[_sa] then
            _seen_qrc[_sa] = true
            local _qrc_name = stem_of(basename(_sa))
            local _checksum = _autogen_path_checksum(t, _sa)
            local _adir = _autogen_dir_for(t)
            local _out = _adir .. "/" .. _checksum .. "/qrc_" .. _qrc_name .. ".cpp"
            local _deps = {_sa}
            local _qdata = read_all(_sa)
            if _qdata then
              local _qdir = dirname(_sa)
              for _res in _qdata:gmatch("<file[^>]*>([^<]+)</file>") do
                local _rf = _res:gsub("^%s+", ""):gsub("%s+$", "")
                if _rf ~= "" then
                  if _rf:sub(1,1) ~= "/" then _rf = _qdir .. "/" .. _rf end
                  if file_exists(_rf) then _deps[#_deps+1] = _rf end
                end
              end
            end
            local _rcc = qt_tool_path({"Qt5Core_RCC_EXECUTABLE", "Qt6Core_RCC_EXECUTABLE", "QT_RCC_EXECUTABLE"}, "rcc")
            local _cmd = {_rcc, "-name", _qrc_name}
            local _topt = t.props.AUTORCC_OPTIONS
            if _topt ~= nil and _topt ~= "" then
              for _, _o in ipairs(list_of(_topt)) do _cmd[#_cmd+1] = tostring(_o) end
            end
            _cmd[#_cmd+1] = "-o"; _cmd[#_cmd+1] = _out; _cmd[#_cmd+1] = _sa
            R.customs[#R.customs+1] = {kind = "output", outputs = {_out}, byproducts = {}, depends = _deps, command = _cmd, segments = {_cmd}, dir = t._dir_rec, workdir = nil, comment = nil}
            t.sources[#t.sources+1] = _out
            t._autorcc_out = t._autorcc_out or {}
            t._autorcc_out[#t._autorcc_out+1] = _out
          end
        end
      end
    end
  end
  -- fold INTERFACE sources from linked interface libraries into consumers
  for _, t in ipairs(real_targets) do
    local _seen_iface = {}
    local _stack = {}
    for _, _lb in ipairs(t.link_libs or {}) do _stack[#_stack+1] = tostring(_lb) end
    local _added_iface = {}
    while #_stack > 0 do
      local _ln = table.remove(_stack)
      local _lo = _ln:match("^%$<LINK_ONLY:(.*)>$") or _ln
      local _rt = targets[resolve_target(_lo)]
      if _rt and not _seen_iface[_rt.name] then
        _seen_iface[_rt.name] = true
        if _rt.iface_sources then
          for _, _is in ipairs(_rt.iface_sources) do
            local _isa = tostring(_is)
            if _isa:sub(1,1) ~= "/" then _isa = _rt.dir_src .. "/" .. _isa end
            _added_iface[#_added_iface+1] = {_isa, _rt.name}
          end
        end
        for _, _sub in ipairs(_rt.link_libs or {}) do _stack[#_stack+1] = tostring(_sub) end
      end
    end
    if #_added_iface > 0 then
      t._iface_srcs = _added_iface
      for _, _pair in ipairs(_added_iface) do
        t.sources[#t.sources+1] = _pair[1]
        t._iface_origin = t._iface_origin or {}
        t._iface_origin[_pair[1]] = _pair[2]
      end
    end
  end
  -- HEADER_FILE_ONLY sources never compile (WebKit unity: originals
  -- are header-only, unified copies are the compile units). Honour
  -- the property in both the object list and the per-source rules;
  -- compiling the original standalone breaks files that only parse
  -- after earlier unity inputs (APIUtils.h VM via JSGlobalObject).
  local function _header_only(t, s)
    local _spmap = R.source_props or {}
    local _sp = src_abs(t, s)
    local _cands = {_norm_path_key(_sp), _sp, _norm_path_key(tostring(s))}
    for _, _c in ipairs(_cands) do
      local _p = _spmap[_c]
      if _p and _p.HEADER_FILE_ONLY ~= nil then return truthy(_p.HEADER_FILE_ONLY) end
    end
    return false
  end
  -- target vars
  local _base_cflags = _flags_with_env(tc.CFLAGS or "", _cflags_final)
  local _base_cxxflags = _flags_with_env(tc.CXXFLAGS or "", _cxxflags_final)
  local function _dir_lang_flags(t, key, envv, base)
    local d = t and t._dir_rec
    if not (d and d.cfg_flags and d.cfg_flags[key] ~= nil) then return nil end
    local v = d.cfg_flags[key]
    if S._is_rope(v) then v = S._rope_flat(v) end
    local eff = _flags_with_env(envv or "", v or "")
    if eff == base then return nil end
    return eff
  end
  for _, t in ipairs(real_targets) do
    local objs = {}
    local _seen_obj = {}
    local _seen_src = {}
    local function _add_source_obj(s)
      local _cls0 = classify_source(s)
      if _cls0 == "OBJECT" then
        -- A pre-built or generated object file in the source list is
        -- linked as-is (zig adds a custom-command-produced zig1.o).
        local _op = rel_or_abs(builddir, src_abs(t, s))
        if not _seen_obj[_op] then _seen_obj[_op] = true; objs[#objs+1] = _op end
      elseif (_cls0 == "C" or _cls0 == "CXX" or _cls0 == "ASM") and not _header_only(t, s) then
        -- Same physical source via two spellings (agnostic/../media_driver_next
        -- vs media_driver_next, media_driver//media_interface double slash)
        -- must compile once. Intel-media-driver lists both spellings;
        -- dedupe by absolute source path, not just object spelling.
        local _abs_s = _norm_path_key(src_abs(t, s))
        if not _seen_src[_abs_s] then
          _seen_src[_abs_s] = true
          local _origin = t._from_obj and t._from_obj[tostring(s)]
          local _obj = (_origin and targets[_origin]) and obj_rel(targets[_origin], s) or obj_rel(t, s)
          if not _seen_obj[_obj] then _seen_obj[_obj] = true; objs[#objs+1] = _obj end
        end
      end
    end
    -- CMake emits normal source objects first, then objects pulled in via
    -- $<TARGET_OBJECTS:...> in source-list order.
    for _, s in ipairs(t.sources or {}) do
      if not (t._from_obj and t._from_obj[tostring(s)]) then _add_source_obj(s) end
    end
    for _, s in ipairs(t.sources or {}) do
      if t._from_obj and t._from_obj[tostring(s)] then _add_source_obj(s) end
    end
    t._objs = objs
    mw(t.name .. "_OBJS := " .. table.concat(objs, " ") .. "\n")
    do
      local cf = _dir_lang_flags(t, "CMAKE_C_FLAGS", tc.CFLAGS, _base_cflags)
      if cf ~= nil then
        local vn = t.name .. "_CFAKE_CFLAGS"
        t._cflags_override = vn
        mw(vn .. " := " .. tostring(cf):gsub("%$", "$$$") .. "\n")
      end
      local cxf = _dir_lang_flags(t, "CMAKE_CXX_FLAGS", tc.CXXFLAGS, _base_cxxflags)
      if cxf ~= nil then
        local vn = t.name .. "_CFAKE_CXXFLAGS"
        t._cxxflags_override = vn
        mw(vn .. " := " .. tostring(cxf):gsub("%$", "$$$") .. "\n")
      end
    end
    if t.type == "OBJECT" then
      mw(t.name .. "_OUT := $(" .. t.name .. "_OBJS)\n")
      local _oabs = {}
      for _, _ob in ipairs(objs) do _oabs[#_oabs+1] = "$(CURDIR)/" .. _ob end
      mw(t.name .. "_OUT_ABS := " .. table.concat(_oabs, " ") .. "\n")
    else
      mw(t.name .. "_OUT := " .. target_out_rel(t) .. "\n")
      mw(t.name .. "_OUT_ABS := $(CURDIR)/" .. target_out_rel(t) .. "\n")
    end
    if t.props.VERSION or t.props.SOVERSION then
      local sv = t.props.SOVERSION or t.props.VERSION
      mw(t.name .. "_SONAME := " .. (t.props.PREFIX ~= nil and t.props.PREFIX or "lib") .. out_name_of(t) .. ".so." .. tostring(sv) .. "\n")
    elseif t.type == "SHARED" then
      mw(t.name .. "_SONAME := " .. (t.props.PREFIX ~= nil and t.props.PREFIX or "lib") .. out_name_of(t) .. ".so\n")
    end
  end
  mw("\n")
  prof("emit-pre-customs")
  -- custom command OUTPUT rules first (so objects can depend on them)
  local generated = {} -- rel path -> true (custom outputs + configure_file outputs)
  for _, g in ipairs(R.gen_headers or {}) do generated[rel_or_abs(builddir, g)] = true end
  -- Sources marked GENERATED via set_source_files_properties are
  -- produced by custom commands whose OUTPUT is often a stamp file
  -- (ppsspp git-version.cpp via something_that_never_exists).
  -- Register a forwarding rule: the generated file depends on the
  -- stamp output of the custom command in the same directory, so
  -- make runs the stamp command (which writes the file) first.
  -- Only when no real rule for the file exists yet.
  do
    local _gen_outs = {}
    for _, c in ipairs(R.customs or {}) do
      if c.kind == "output" then
        for _, o in ipairs(c.outputs or {}) do
          local _oo = tostring(o)
          if _oo:sub(1,1) ~= "/" then _oo = (c.dir and c.dir.bin or builddir) .. "/" .. _oo end
          _gen_outs[rel_or_abs(builddir, _oo)] = true
        end
      end
    end
    for _spk, _spv in pairs(R.source_props or {}) do
      if _spv and _spv.GENERATED and truthy(_spv.GENERATED) then
        local _rel = rel_or_abs(builddir, tostring(_spk))
        -- Bare source-file names like qtcore-config_p.h can be marked
        -- GENERATED by helpers while the real file lives in a subdir.
        -- Do not register a phantom bare path when a real generated
        -- output with that basename already exists.
        local _skip_bare = false
        if not _rel:find("/", 1, true) and not _gen_outs[_rel] then
          for _g in pairs(generated) do
            if basename(_g) == _rel then _skip_bare = true; break end
          end
        end
        if not _skip_bare then
        generated[_rel] = true
        if not _gen_outs[_rel] then
          -- find the stamp output: a custom output in the same dir
          -- whose command mentions this file's stem is unknowable;
          -- use the directory-local stamp outputs list.
          local _stamps = {}
          for _, c in ipairs(R.customs or {}) do
            if c.kind == "output" then
              local _cd = c.dir and c.dir.bin or builddir
              for _, o in ipairs(c.outputs or {}) do
                local _oo = tostring(o)
                if _oo:sub(1,1) ~= "/" then _oo = _cd .. "/" .. _oo end
                if dirname(_oo) == dirname(tostring(_spk):sub(1,1) == "/" and tostring(_spk) or (builddir .. "/" .. tostring(_spk))) then
                  _stamps[#_stamps+1] = rel_or_abs(builddir, _oo)
                end
              end
            end
          end
          if #_stamps > 0 then
            mw(_rel .. ": " .. table.concat(_stamps, " ") .. "\n\n")
          end
        end
        end
      end
    end
  end
  for _, c in ipairs(R.customs or {}) do
    if c.kind == "target" then
      for _, o in ipairs(c.byproducts or {}) do
        local _o = tostring(o)
        if _o:sub(1,1) ~= "/" then _o = (c.dir and c.dir.bin or builddir) .. "/" .. _o end
        mw(rel_or_abs(builddir, _o) .. ": " .. c.name .. "\n")
      end
    end
    if c.kind == "output" then
      for _, o in ipairs(c.outputs or {}) do
        local _oo = tostring(o)
        if _oo:sub(1,1) ~= "/" then _oo = (c.dir and c.dir.bin or builddir) .. "/" .. _oo end
        generated[rel_or_abs(builddir, _oo)] = true
      end
      for _, o in ipairs(c.byproducts or {}) do generated[rel_or_abs(builddir, o)] = true end
    elseif c.kind == "target" then
      for _, o in ipairs(c.byproducts or {}) do
        local _o = tostring(o)
        if _o:sub(1,1) ~= "/" then _o = (c.dir and c.dir.bin or builddir) .. "/" .. _o end
        generated[rel_or_abs(builddir, _o)] = true
      end
    end
  end
  -- header-scan indexes (built once): basename -> generated paths, unique generated dirs,
  -- plus suffix -> generated path for one-lookup resolution of include names.
  local _gen_by_base = {}
  local _gen_by_suffix = {}
  local _gen_dirs_list = {}
  local _gen_dirs_seen = {}
  for _g in pairs(generated) do
    local _b = basename(_g)
    _gen_by_base[_b] = _gen_by_base[_b] or {}
    _gen_by_base[_b][#_gen_by_base[_b]+1] = _g
    do
      local _suf = _g
      _gen_by_suffix[_suf] = _g
      local _pp = _suf:find("/", 1, true)
      while _pp do
        _suf = _suf:sub(_pp + 1)
        if _suf ~= "" and _gen_by_suffix[_suf] == nil then _gen_by_suffix[_suf] = _g end
        _pp = _suf:find("/", 1, true)
      end
    end
    local _gd = _g
    if _gd:sub(1,1) ~= "/" then _gd = builddir .. "/" .. _gd end
    _gd = dirname(_gd)
    if not _gen_dirs_seen[_gd] then _gen_dirs_seen[_gd] = true; _gen_dirs_list[#_gen_dirs_list+1] = _gd end
  end
  -- directory flags lookup: find dir record by src path
  local function dir_for(t)
    for _, d in ipairs(dir_stack) do end
    return t._dir_rec
  end
  -- We did not retain per-target dir records for defines/includes; targets store dir_src/bin.
  -- Directory-level flags were recorded on dir_stack entries during eval but popped.
  -- Fallback: use scope-level CMAKE_C_FLAGS etc from tc; directory defines/includes are
  -- additionally captured via _dir_rec when add_* was called (see eval: t._dir_rec set below if present).
  local function recipe_escape(s)
    return tostring(s):gsub("\n", "\\\n")
  end
  local function esc_dollars(s)
    s = tostring(s)
    -- Protect $(*_OUT*) make refs and the  marker byte itself.
    --  is the map_command_first prefix for OUT_ABS tokens; the
    -- output-kind emit strips it into parts before this join, but
    -- script_mode_command segments (cmake -E chdir ...) carry it
    -- through. Convert \003$(X) to $(X) here so make expands it.
    s = s:gsub("\003%$%(([%w_-]+_OUT[%w_]*)%)", function(_r) return "\001" .. _r .. "\002" end)
    s = s:gsub("%$%(([%w_-]+_OUT[%w_]*)%)", function(_r) return "\001" .. _r .. "\002" end)
    s = s:gsub("%$%(CFAKE_EXECUTABLE%)", "\001CFAKE_EXECUTABLE\002")
    s = s:gsub("%$", "$$")
    s = s:gsub("\001([%w_-]+_OUT[%w_]*)\002", function(_r) return "$(" .. _r .. ")" end)
    s = s:gsub("\001CFAKE_EXECUTABLE\002", "$(CFAKE_EXECUTABLE)")
    return s
  end
  local function map_command_first(e)
    if e == "Python3::Interpreter" or e == "Python::Interpreter" then
      local _px = get_var("Python3_EXECUTABLE") or get_var("Python_EXECUTABLE") or get_var("PYTHON_EXECUTABLE")
      if _px and _px ~= "" and _px ~= "Python3_EXECUTABLE-NOTFOUND" then return _px end
      local _h = io.popen("command -v python3 2>/dev/null")
      if _h then local _p2 = (_h:read("*l") or ""):gsub("%s+$", ""); _h:close(); if _p2 ~= "" then return _p2 end end
      return "python3"
    end
    local rt = targets[resolve_target(e)]
    if rt and rt.imported then
      local loc = rt.props.IMPORTED_LOCATION or ""
      if loc == "" then for _k, _v in pairs(rt.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then loc = _v; break end end end
      if loc ~= "" then return loc end
      if e == "Python3::Interpreter" or e == "Python::Interpreter" then
        local _px = get_var("Python3_EXECUTABLE") or get_var("Python_EXECUTABLE") or get_var("PYTHON_EXECUTABLE")
        if _px and _px ~= "" then return _px end
        local _h = io.popen("command -v python3 2>/dev/null")
        if _h then local _p2 = (_h:read("*l") or ""):gsub("%s+$", ""); _h:close(); if _p2 ~= "" then return _p2 end end
      end
      return e
    end
    if e == "Python3::Interpreter" or e == "Python::Interpreter" then
      local _px = get_var("Python3_EXECUTABLE") or get_var("Python_EXECUTABLE") or get_var("PYTHON_EXECUTABLE")
      if _px and _px ~= "" then return _px end
    end
    if rt and rt.type ~= "INTERFACE" then
      return "\003$(" .. resolve_target(e) .. "_OUT_ABS)"
    end
    return e
  end
  local function command_target_dep(c)
    local segs2 = c.segments
    if not segs2 or #segs2 == 0 then segs2 = {c.command} end
    local out = {}
    for _, seg in ipairs(segs2) do
      if seg and seg[1] then
        local e0 = expand_all(tostring(seg[1]), nil)
        local rt = targets[resolve_target(e0)]
        if rt and not rt.imported and rt.type ~= "INTERFACE" then out[#out+1] = "$(" .. resolve_target(e0) .. "_OUT)" end
      end
    end
    return out
  end
  for _, c in ipairs(R.customs or {}) do
    if c.kind == "output" then
      local outs = {}
      for _, o in ipairs(c.outputs or {}) do
        local _oo = tostring(o)
        if _oo:sub(1,1) ~= "/" then _oo = (c.dir and c.dir.bin or builddir) .. "/" .. _oo end
        outs[#outs+1] = rel_or_abs(builddir, _oo)
      end
      -- BYPRODUCTS name real files the command creates. Give each
      -- its own rule forwarding to the OUTPUT rule so objects that
      -- list a byproduct as a source (WebKit Settings.cpp via
      -- GenerateSettings.rb) find a rule. Without it make stops
      -- with "No rule to make target ...".
      for _, o in ipairs(c.byproducts or {}) do
        local _oo = tostring(o)
        if _oo:sub(1,1) ~= "/" then _oo = (c.dir and c.dir.bin or builddir) .. "/" .. _oo end
        local _rel = rel_or_abs(builddir, _oo)
        local _dup = false
        for _, _x in ipairs(outs) do if _x == _rel then _dup = true; break end end
        if not _dup then outs[#outs+1] = _rel end
        mw(_rel .. ": " .. table.concat(outs, " ") .. "\n\n")
      end
      local deps = {}
      local _flat_out_deps = {}
      for _, d in ipairs(c.depends or {}) do _flat_out_deps[#_flat_out_deps+1] = tostring(d) end
      for _, d in ipairs(_flat_out_deps) do
        local _draw = tostring(d)
        local _dds = {_draw}
        if _draw:find(";", 1, true) or _draw:find("$<", 1, true) or _draw:find("${", 1, true) then
          local dd0 = expand_genex_in_string(_draw, nil)
          dd0 = expand_all(_draw, nil)
          _dds = list_of(dd0)
        end
        for _, _dp in ipairs(_dds) do
        dd = tostring(_dp)
        if dd:sub(1,1) == "/" then
          deps[#deps+1] = rel_or_abs(builddir, dd)
        else
          local rt = targets[resolve_target(dd)]
          if rt and not rt.imported and rt.type ~= "INTERFACE" then deps[#deps+1] = "$(" .. resolve_target(dd) .. "_OUT)"
          elseif custom_targets[dd] then deps[#deps+1] = dd
          elseif generated[dd] then deps[#deps+1] = dd
          elseif generated[(c.dir and c.dir.bin or builddir) .. "/" .. dd] then deps[#deps+1] = rel_or_abs(builddir, (c.dir and c.dir.bin or builddir) .. "/" .. dd)
          elseif generated[rel_or_abs(builddir, (c.dir and c.dir.bin or builddir) .. "/" .. dd)] then deps[#deps+1] = rel_or_abs(builddir, (c.dir and c.dir.bin or builddir) .. "/" .. dd)
          elseif file_exists((c.dir and c.dir.src or builddir) .. "/" .. dd) then deps[#deps+1] = rel_or_abs(builddir, (c.dir and c.dir.src or builddir) .. "/" .. dd)
          else deps[#deps+1] = dd end
        end
        end
      end
      for _, _cd in ipairs(command_target_dep(c)) do deps[#deps+1] = _cd end
      local _primary_out = outs[1]
      local _secondary_outs = {}
      for _oi = 2, #outs do _secondary_outs[#_secondary_outs+1] = outs[_oi] end
      mw(_primary_out .. ": " .. table.concat(deps, " ") .. "\n")
      -- WORKING_DIRECTORY resolves relative to the current binary
      -- dir (oracle). "." and "./" mean that dir itself. Strip a
      -- trailing slash so cd target joins cleanly.
      local _wdraw = c.workdir
      if _wdraw then
        _wdraw = expand_all(tostring(_wdraw), nil)
        _wdraw = _wdraw:gsub("/+$", "")
        if _wdraw == "." then _wdraw = (c.dir and c.dir.bin) or builddir
        elseif _wdraw:sub(1,1) ~= "/" then _wdraw = ((c.dir and c.dir.bin) or builddir) .. "/" .. _wdraw end
        _wdraw = rel_or_abs(builddir, _wdraw)
      end
      local wd = _wdraw and ("cd " .. shell_quote(_wdraw) .. " && ") or ""
      if not _wdraw and outs[1] then
        -- Oracle runs custom commands with cwd = the current binary
        -- directory and creates every OUTPUT directory first.
        -- cfake historically cd'ed into the first OUTPUT dir, which
        -- breaks tools that create sibling dirs themselves
        -- (mysql comp_err: --out-dir=.../sql/share/ then mkdir
        -- <lang> under it; from include/ the mkdir fails). Create
        -- all OUTPUT dirs, then cd to the current binary dir.
        local _mk = {}
        local _seen_od = {}
        for _, _o in ipairs(outs) do
          local _od2 = dirname(_o)
          if _od2 ~= "." and _od2 ~= "" and not _seen_od[_od2] then _seen_od[_od2] = true; _mk[#_mk+1] = _od2 end
        end
        local _cbd = rel_or_abs(builddir, (c.dir and c.dir.bin) or builddir)
        local _prefix = ""
        if #_mk > 0 then _prefix = "mkdir -p " .. table.concat(_mk, " ") .. " && " end
        wd = _prefix .. "cd " .. shell_quote(_cbd) .. " && "
      end
      local cmdline = {}
      for _, a in ipairs(c.command or {}) do
        local e = expand_all(tostring(a), nil)
        if e == ">" or e == ">>" or e == "<" or e == "&&" or e == "|" or e == ";" or e:sub(1,1) == ">" then
          cmdline[#cmdline+1] = e
        else
          cmdline[#cmdline+1] = shell_quote(e)
        end
      end
      do
        local segcmds = {}
        local segs = c.segments
        if not segs or #segs == 0 then segs = (c.command and #c.command > 0) and {c.command} or {} end
        for _seg_i, seg in ipairs(segs) do
          local sc = script_mode_command(seg)
          if sc then
            segcmds[#segcmds+1] = esc_dollars(sc)
          else
            local parts = {}
            if tostring(seg[2] or "") == "ARGS" then local _ns = {seg[1]}; for _i = 3, #seg do _ns[#_ns+1] = seg[_i] end; seg = _ns end
            local _first = true
            local _segq = (c.segq and c.segq[_seg_i]) or c._qflags
            for _ai, a in ipairs(seg) do
              local _e = expand_all(tostring(a), nil)
              -- Quoted empty args ("") are real empty words. Unquoted
              -- empty expansions (${empty}) drop. Raw arg text ""
              -- means a quoted empty token; _cqf is the fallback for
              -- computed empties. BoringSSL perlasm flavor arg.
              if _e == "" and (tostring(a) == "" or (_segq and _segq[_ai])) then _e = "\001QEMPTY\001" end
              -- COMMAND_EXPAND_LISTS splits semicolon lists into
              -- separate shell words, even for quoted/VERBATIM args.
              if _e == CFAKE_EXE_PATH and _e ~= "" then _e = "\003$(CFAKE_EXECUTABLE)" end
              if _e ~= "\001QEMPTY\001" and c.expand_lists and _e:find(";", 1, true) then
                for _p in (_e .. ";"):gmatch("(.-);") do
                  if _p ~= "" then
                    local _pp = _p
                    if _first then _pp = map_command_first(_pp); _first = false end
                    parts[#parts+1] = shell_quote_recipe(_pp)
                  end
                end
                _first = false
                goto _continue_seg
              end
              if _first then _e = map_command_first(_e); _first = false end
              -- List expansion without COMMAND_EXPAND_LISTS: an
              -- unquoted arg expanding to a;b becomes two words
              -- (empty pieces drop). Quoted args stay one word.
              -- VERBATIM keeps every argv token whole: semicolons
              -- inside one argument stay inside it (innoextract
              -- VersionScript -DVERSION_SOURCES=a;b;c).
              if _e ~= "\001QEMPTY\001" and _e:find(";", 1, true) and not c.verbatim and not (_segq and _segq[_ai]) and _ai > 1 then
                for _p in (_e .. ";"):gmatch("(.-);") do
                  if _p ~= "" then parts[#parts+1] = shell_quote_recipe(_p) end
                end
                _first = false
                goto _continue_seg
              end
              if _e == "\001QEMPTY\001" then
                -- Oracle drops empty expansions in COMMAND (empty
                -- PERLASM_FLAGS vanishes; perl sees elf sha512).
                -- A literal "" in source is indistinguishable here
                -- after expansion, so drop like oracle. The perl
                -- flavor-arg probe showed '' shifts $output and
                -- breaks boringssl sha512 generation.
              elseif _e == "" then
                -- Unquoted empty expansion vanishes.
              elseif _e == ">" or _e == ">>" or _e == "<" or _e == "&&" or _e == "||" or _e == "|" or _e == ";" or _e:sub(1,1) == ">" or _e:sub(1,1) == "<" then
                parts[#parts+1] = _e
              elseif _e:sub(1,1) == "\003" then
                parts[#parts+1] = _e:sub(2)
              else
                parts[#parts+1] = shell_quote_recipe(_e)
              end
              ::_continue_seg::
              _first = false
            end
            segcmds[#segcmds+1] = table.concat(parts, " ")
          end
        end
        -- Every segment is already make-escaped (shell_quote_recipe
        -- and esc_dollars double the dollar signs once each).
        if #segcmds > 0 then mw("\t$(Q)" .. wd .. recipe_escape(table.concat(segcmds, " && ")) .. "\n") end
      end
      for _, _sec in ipairs(_secondary_outs) do
        mw("\n" .. _sec .. ": " .. _primary_out .. "\n")
        mw("\t$(Q)test -e \"$@\" || touch \"$@\"\n")
      end
      mw("\n")
    elseif c.kind == "target" then
      local deps = {}
      local _flatdeps = {}
      for _, d in ipairs(c.depends or {}) do _flatdeps[#_flatdeps+1] = tostring(d) end
      c.depends = _flatdeps
      for _, d in ipairs(c.depends or {}) do
        local _draw2 = tostring(d)
        local _dds2 = {_draw2}
        if _draw2:find(";", 1, true) or _draw2:find("$<", 1, true) then
          _dds2 = list_of(expand_genex_in_string(_draw2, nil))
        end
        for _, _dp2 in ipairs(_dds2) do
        dd = tostring(_dp2)
        if dd:sub(1,1) == "/" then
          deps[#deps+1] = rel_or_abs(builddir, dd)
        else
          local rt = targets[resolve_target(dd)]
          if rt and not rt.imported and rt.type ~= "INTERFACE" then deps[#deps+1] = "$(" .. resolve_target(dd) .. "_OUT)"
          elseif custom_targets[dd] then deps[#deps+1] = dd
          elseif generated[dd] then deps[#deps+1] = dd
          elseif generated[(c.dir and c.dir.bin or builddir) .. "/" .. dd] then deps[#deps+1] = rel_or_abs(builddir, (c.dir and c.dir.bin or builddir) .. "/" .. dd)
          elseif generated[rel_or_abs(builddir, (c.dir and c.dir.bin or builddir) .. "/" .. dd)] then deps[#deps+1] = rel_or_abs(builddir, (c.dir and c.dir.bin or builddir) .. "/" .. dd)
          else deps[#deps+1] = dd end
        end
        end
      end
      for _, _cd in ipairs(command_target_dep(c)) do deps[#deps+1] = _cd end
      mw(c.name .. ": " .. table.concat(deps, " ") .. "\n")
      do
        local _segs = c.segments
        if not _segs or #_segs == 0 then _segs = (c.command and #c.command > 0) and {c.command} or {} end
        local _twd = ""
        if c.workdir then _twd = "cd " .. shell_quote(c.workdir) .. " && " end
        for _segi2, _seg in ipairs(_segs) do
          if #_seg > 0 then
            local _sc = script_mode_command(_seg)
            if _sc then
              mw("\t$(Q)" .. _twd .. recipe_escape(esc_dollars(_sc)) .. "\n")
            else
              local _parts = {}
              if tostring(_seg[2] or "") == "ARGS" then local _ns = {_seg[1]}; for _i = 3, #_seg do _ns[#_ns+1] = _seg[_i] end; _seg = _ns end
              local _first2 = true
              local _segq2 = (c.segq and c.segq[_segi2]) or c._qflags
              for _ai2, _a in ipairs(_seg) do
                local _e = expand_all(tostring(_a), nil)
                if _first2 then _e = map_command_first(_e); _first2 = false end
                if _e ~= "\001QEMPTY\001" and _e:find(";", 1, true) and not c.verbatim and not (_segq2 and _segq2[_ai2]) and _ai2 > 1 then
                  for _p in (_e .. ";"):gmatch("(.-);") do
                    if _p ~= "" then _parts[#_parts+1] = shell_quote_recipe(_p) end
                  end
                elseif _e == ">" or _e == ">>" or _e == "<" or _e == "&&" or _e == "||" or _e == "|" or _e == ";" or _e:sub(1,1) == ">" or _e:sub(1,1) == "<" then _parts[#_parts+1] = _e
                elseif _e:sub(1,1) == "\003" then _parts[#_parts+1] = _e:sub(2)
                else _parts[#_parts+1] = shell_quote_recipe(_e) end
                _first2 = false
              end
              mw("\t$(Q)" .. _twd .. recipe_escape(table.concat(_parts, " ")) .. "\n")
            end
          end
        end
      end
      mw(".PHONY: " .. c.name .. "\n\n")
    elseif c.kind == "target_phase" then
      -- POST_BUILD: stamp depends on the built target file, so it runs after link.
      -- The stamp is added to `all:` by the pre-scan below the all: line.
      local t = targets[resolve_target(c.target)]
      if t then
        t._phase_n = (t._phase_n or 0) + 1
        local stamp = "POST_" .. t.name .. "_" .. t._phase_n
        mw(stamp .. ": $(" .. t.name .. "_OUT)\n")
        local _wdraw = c.workdir and expand_all(tostring(c.workdir), nil) or nil
        local _wdbase = _wdraw or t.dir_bin
        -- cmake --install <dir> resolves <dir> against the process cwd.
        -- Oracle runs POST_BUILD commands with cwd = the target binary
        -- dir, so ".." means the top build dir only when the target
        -- binary dir is a direct child of it. When the target sits
        -- deeper, ".." lands in a subdirectory with no Makefile.
        -- Rewrite a leading ".." segment of --install args to the
        -- absolute top build dir; deeper ".." forms resolve by
        -- walking up _wdbase first, then the top dir.
        local _wd = "cd " .. shell_quote(rel_or_abs(builddir, _wdbase)) .. " && "
        local function _fix_install_seg(_sg)
          local _out = {}
          local _i = 1
          while _i <= #_sg do
            local _a = tostring(_sg[_i] or "")
            local _isinst = _a == "--install"
            if not _isinst and _a:sub(1, 10) == "--install=" then
              local _rest = _a:sub(11)
              _out[#_out+1] = "--install=" .. _fix_install_path(_rest, _wdbase)
              _i = _i + 1
            elseif _isinst and _i + 1 <= #_sg then
              _out[#_out+1] = _a
              _out[#_out+1] = _fix_install_path(tostring(_sg[_i+1]), _wdbase)
              _i = _i + 2
            else
              _out[#_out+1] = _a
              _i = _i + 1
            end
          end
          return _out
        end
        local _segs4 = c.segments
        if not _segs4 or #_segs4 == 0 then _segs4 = {c.command} end
        for _, _seg4 in ipairs(_segs4) do
          if _seg4 and tostring(_seg4[2] or "") == "ARGS" then local _ns = {_seg4[1]}; for _i = 3, #_seg4 do _ns[#_ns+1] = _seg4[_i] end; _seg4 = _ns end
          _seg4 = _fix_install_seg(_seg4)
          local _sc = script_mode_command(_seg4)
          if _sc then
            mw("\t$(Q)" .. _wd .. recipe_escape(esc_dollars(_sc)) .. "\n")
          elseif _seg4 and #_seg4 > 0 then
            local _parts4 = {}
            local _first4 = true
            for _, _a4 in ipairs(_seg4) do
              local _e4 = expand_all(tostring(_a4), nil)
              if _first4 then _e4 = map_command_first(_e4); _first4 = false end
              if _e4 == ">" or _e4 == ">>" or _e4 == "<" or _e4 == "&&" or _e4 == "||" or _e4 == "|" or _e4 == ";" or _e4:sub(1,1) == ">" or _e4:sub(1,1) == "<" then _parts4[#_parts4+1] = _e4
              elseif _e4:sub(1,1) == "\003" then _parts4[#_parts4+1] = _e4:sub(2)
              else _parts4[#_parts4+1] = shell_quote_recipe(_e4) end
            end
            mw("\t$(Q)" .. _wd .. recipe_escape(table.concat(_parts4, " ")) .. "\n")
          end
        end
        mw(".PHONY: " .. stamp .. "\n\n")
      end
    end
  end
  -- phony rules for INTERFACE targets (add_dependencies endpoints): depend on their DEPENDS_ON deps
  for _, _iname in ipairs(R.target_order or {}) do
    local t = targets[resolve_target(_iname)]
    if t and t.type == "OBJECT" and not t.name:find(":", 1, true) and not t.name:find("%%", 1, true) then
      mw(t.name .. ": $(" .. t.name .. "_OBJS)\n")
      mw(".PHONY: " .. t.name .. "\n\n")
    elseif t and t.type == "INTERFACE" and not t.name:find(":", 1, true) and not t.name:find("%%", 1, true) then
      local _srcdeps = {}
      for _, _s in ipairs(t.sources or {}) do
        local _ss = tostring(_s)
        if _ss:sub(1,1) ~= "/" then
          if file_exists(t.dir_src .. "/" .. _ss) then _ss = t.dir_src .. "/" .. _ss
          else _ss = t.dir_bin .. "/" .. _ss end
        end
        _srcdeps[#_srcdeps+1] = rel_or_abs(builddir, _ss)
      end
      mw(t.name .. ": " .. deps_on_str(t) .. " " .. table.concat(_srcdeps, " ") .. "\n")
      mw(".PHONY: " .. t.name .. "\n\n")
    end
  end
  prof("emit-pre-objects")
  -- object + link rules
  local _obj_i = 0
  for _, t in ipairs(real_targets) do
    _obj_i = _obj_i + 1
    local _ep_t0 = _ep_on and _now() or 0
    local _ep_t1, _ep_t2 = 0, 0
    if os.getenv("CFAKE_PROFILE") and (_obj_i % 200 == 0 or _obj_i == 1) then io.stderr:write("PROFILE objects " .. _obj_i .. "/" .. #real_targets .. " t=" .. string.format("%.2f", _now() - S._prof_t0) .. " cur=" .. t.name .. "\n") end
    local host = host_of_target(t)
    local is_cxx_t = (t.lang == "CXX")
    if not is_cxx_t then
      for _, _s in ipairs(t.sources or {}) do if classify_source(_s) == "CXX" then is_cxx_t = true; break end end
    end
    if not is_cxx_t then
      local _seen_l = {}; local _stack_l = {}
      for _, _lb in ipairs(t.link_libs or {}) do _stack_l[#_stack_l+1] = tostring(_lb) end
      while #_stack_l > 0 and not is_cxx_t do
        local _ln = table.remove(_stack_l)
        local _lo = _ln:match("^%$<LINK_ONLY:(.*)>$") or _ln
        local _rt = targets[resolve_target(_lo)]
        if _rt and not _seen_l[_rt.name] then
          _seen_l[_rt.name] = true
          if _rt.lang == "CXX" then is_cxx_t = true; break end
          for _, _s in ipairs(_rt.sources or {}) do if classify_source(_s) == "CXX" then is_cxx_t = true; break end end
          for _, _sub in ipairs(_rt.link_libs or {}) do _stack_l[#_stack_l+1] = tostring(_sub) end
        end
      end
    end
    do
      local _ll = t.props.LINKER_LANGUAGE
      if _ll ~= nil then
        _ll = tostring(_ll):upper()
        if _ll == "C" then is_cxx_t = false
        elseif _ll == "CXX" or _ll == "C++" then is_cxx_t = true end
      end
    end
    local ar_tool = host and "ar" or "$(AR)"
    local ranlib_tool = host and "ranlib" or "$(RANLIB)"
    -- compile flags: required(target) + dir + props, then user CPPFLAGS/CFLAGS last (blog5),
    -- but compiler flags from CMAKE_C_FLAGS var already include user CFLAGS via init; tc flags are the env copy.
    -- Compose: $(CPPFLAGS) already in config.mak; put target flags first, then defaults.
    local _export_def = nil
    do
      if ((t.type == "SHARED" or t.type == "MODULE") or (t.type == "EXECUTABLE" and truthy(t.props.ENABLE_EXPORTS))) and not t.imported then
        local _ds = t.props.DEFINE_SYMBOL
        if _ds == nil then _ds = tostring(t.name):gsub("[^%w_]", "_") .. "_EXPORTS"
        elseif S._is_rope(_ds) then _ds = S._rope_flat(_ds) end
        if _ds ~= false and _ds ~= "" then _export_def = tostring(_ds) end
      end
    end
    local _pch_headers = {}
    local _pch_rel = nil
    do
      local _dis = t.props.DISABLE_PRECOMPILE_HEADERS
      if _dis == nil then _dis = S._get_tgt_var(R, t, "CMAKE_DISABLE_PRECOMPILE_HEADERS") end
      if not truthy(_dis) then
        local _ph = t.props.PRECOMPILE_HEADERS or ""
        if S._is_rope(_ph) then _ph = S._rope_flat(_ph) end
        if _ph ~= "" then
          local _saved_lang = S._genex_lang
          S._genex_lang = "CXX"
          local _expanded = expand_tokens_for_target(list_of(_ph), t.name)
          S._genex_lang = _saved_lang
          for _, _h in ipairs(_expanded) do
            local _hs = tostring(_h)
            if _hs ~= "" then
              local _ha = _hs
              if _ha:sub(1,1) ~= "/" and not _ha:find("$<", 1, true) then _ha = t.dir_src .. "/" .. _ha end
              _pch_headers[#_pch_headers+1] = _ha
            end
          end
          if #_pch_headers > 0 then
            _pch_rel = S._rel_join(rel_or_abs(CFAKE_BUILDDIR, t.dir_bin), "CMakeFiles/" .. t.name .. ".dir/cmake_pch.hxx")
            local _pch_abs = _pch_rel
            if _pch_rel:sub(1,1) ~= "/" then _pch_abs = CFAKE_BUILDDIR .. "/" .. _pch_rel end
            local _h = io.popen("mkdir -p -- '" .. dirname(_pch_abs):gsub("'", "'\\''") .. "'"); if _h then _h:close() end
            local _pf = io.open(_pch_abs, "w")
            if _pf then
              _pf:write("/* generated by cfake */\n#pragma GCC system_header\n#ifdef __cplusplus\n")
              for _, _hh in ipairs(_pch_headers) do _pf:write("#include \"" .. tostring(_hh):gsub("\\", "\\\\"):gsub("\"", "\\\"") .. "\"\n") end
              _pf:write("#endif\n")
              _pf:close()
            end
          end
        end
      end
    end
    local incs = {}
    for _, x in ipairs(expand_tokens_for_target(t.includes_priv or {}, t.name)) do incs[#incs+1] = x end
    -- includes_pub holds PUBLIC+INTERFACE (see apply_scope); both reach consumers.
    -- For this target's own compile, PUBLIC applies but INTERFACE does not.
    -- apply_scope put PUBLIC dirs in both priv and pub, INTERFACE only in pub,
    -- so priv already carries exactly this target's dirs. Nothing more to add.
    -- directory includes via target _dir_rec if set
    local dir_incs, dir_defs, dir_opts = {}, {}, {}
    if truthy(S._get_tgt_var(R, t, "CMAKE_INCLUDE_CURRENT_DIR")) then
      dir_incs[#dir_incs+1] = t.dir_bin
      dir_incs[#dir_incs+1] = t.dir_src
    end
    if t._dir_rec then
      local _dp = t._dir_rec.dir_props or {}
      local function _add_dir_tokens(dest, raw)
        if raw == nil then return end
        if S._is_rope(raw) then raw = S._rope_flat(raw) end
        for _tok in tostring(raw):gmatch("[^;]+") do
          if _tok ~= "" then
            for _, _e in ipairs(expand_tokens_for_target({_tok}, t.name)) do dest[#dest+1] = _e end
          end
        end
      end
      for _, x in ipairs(t._dir_rec.includes or {}) do
        if tostring(x):find("$<", 1, true) then dir_incs[#dir_incs+1] = x
        else for _, _e in ipairs(expand_tokens_for_target({x}, t.name)) do dir_incs[#dir_incs+1] = _e end end
      end
      for _, x in ipairs(t._dir_rec.defines or {}) do
        if tostring(x):find("$<", 1, true) then dir_defs[#dir_defs+1] = x
        else for _, _e in ipairs(expand_tokens_for_target({x}, t.name)) do dir_defs[#dir_defs+1] = _e end end
      end
      for _, x in ipairs(t._dir_rec.compile_opts or {}) do
        if tostring(x):find("$<", 1, true) then dir_opts[#dir_opts+1] = x
        else for _, _e in ipairs(expand_tokens_for_target({x}, t.name)) do dir_opts[#dir_opts+1] = _e end end
      end
      _add_dir_tokens(dir_incs, _dp.INCLUDE_DIRECTORIES)
      _add_dir_tokens(dir_defs, _dp.COMPILE_DEFINITIONS)
      _add_dir_tokens(dir_opts, _dp.COMPILE_OPTIONS)
    end
    local _skip_defs = S._target_skip_set and S._target_skip_set(t, "COMPILE_DEFINITIONS") or nil
    local _skip_opts = S._target_skip_set and S._target_skip_set(t, "COMPILE_OPTIONS") or nil
    local _iface_incs, _iface_defs, _iface_opts, _iface_stds, _iface_linkopts = collect_link_interface(t, _skip_defs, _skip_opts)
    for _, x in ipairs(expand_tokens_for_target(_iface_incs, t.name)) do incs[#incs+1] = x end
    local defs = {}
    for _, x in ipairs(expand_tokens_for_target(t.defs_priv or {}, t.name)) do defs[#defs+1] = x end
    if t.props.COMPILE_DEFINITIONS and t.props.COMPILE_DEFINITIONS ~= "" then
      for _, x in ipairs(expand_tokens_for_target(split_top(t.props.COMPILE_DEFINITIONS, ";"), t.name)) do defs[#defs+1] = x end
    end
    if t.props.INTERFACE_COMPILE_DEFINITIONS and t.imported then
      -- imported targets handled via collect_link_interface; nothing here
    end
    for _, x in ipairs(expand_tokens_for_target(_iface_defs, t.name)) do defs[#defs+1] = x end
    for _, x in ipairs(dir_defs) do for _, part in ipairs(list_of(tostring(x))) do defs[#defs+1] = part end end
    if _export_def ~= nil then defs[#defs+1] = _export_def end
    local opts = {}
    for _, x in ipairs(expand_tokens_for_target(t.opts_priv or {}, t.name)) do opts[#opts+1] = x end
    for _, x in ipairs(expand_tokens_for_target(_iface_opts, t.name)) do opts[#opts+1] = x end
    for _, x in ipairs(dir_opts) do for _, part in ipairs(list_of(tostring(x))) do opts[#opts+1] = part end end
    local gnu_std = ""
    local _want_cstd, _want_cxxstd = t.props.C_STANDARD, t.props.CXX_STANDARD
    local _cstd_explicit = _want_cstd ~= nil
    local _cxxstd_explicit = _want_cxxstd ~= nil
    local _want_cext, _want_cxxext = t.props.C_EXTENSIONS, t.props.CXX_EXTENSIONS
    if _want_cext == nil then
      local _dext = S._get_tgt_var(R, t, "CMAKE_C_EXTENSIONS")
      if _dext ~= nil and _dext ~= "" then _want_cext = _dext end
    end
    if _want_cxxext == nil then
      local _dext = S._get_tgt_var(R, t, "CMAKE_CXX_EXTENSIONS")
      if _dext ~= nil and _dext ~= "" then _want_cxxext = _dext end
    end
    if not _want_cstd then
      local _dc = S._get_tgt_var(R, t, "CMAKE_C_STANDARD")
      if _dc and _dc ~= "" then _want_cstd = tostring(_dc); _cstd_explicit = true end
    end
    if not _want_cxxstd then
      local _dcxx = S._get_tgt_var(R, t, "CMAKE_CXX_STANDARD")
      if _dcxx and _dcxx ~= "" then _want_cxxstd = tostring(_dcxx); _cxxstd_explicit = true end
    end
    local function _merge_std(want, feat)
      if not feat or feat == "" then return want end
      if not want or want == "" then return tostring(feat) end
      local wn, fn = tonumber(want), tonumber(feat)
      if wn and fn then return fn > wn and tostring(feat) or want end
      return want
    end
    for _, _sf in ipairs(_iface_stds or {}) do
      local _ss = tostring(_sf)
      local _n = _ss:match("^(?:cxx?_std_)(%d+)$")
      if _ss:sub(1,4) == "cxx_" then
        _want_cxxstd = _merge_std(_want_cxxstd, _n)
      elseif _ss:sub(1,2) == "c_" then
        _want_cstd = _merge_std(_want_cstd, _n)
      end
    end
    if t._feat_cxxstd then _want_cxxstd = _merge_std(_want_cxxstd, t._feat_cxxstd) end
    if t._feat_cstd then _want_cstd = _merge_std(_want_cstd, t._feat_cstd) end
    if not _cstd_explicit and _want_cstd then
      local _def = S._default_std and S._default_std.C
      if _def and tonumber(_want_cstd) and tonumber(_want_cstd) <= _def then _want_cstd = nil end
    end
    if not _cxxstd_explicit and _want_cxxstd then
      local _def = S._default_std and S._default_std.CXX
      if _def and tonumber(_want_cxxstd) and tonumber(_want_cxxstd) <= _def then _want_cxxstd = nil end
    end
    local _cext_on = (_want_cext == nil) or truthy(_want_cext)
    local _cxxext_on = (_want_cxxext == nil) or truthy(_want_cxxext)
    local _c_stdflag = _want_cstd and (" -std=" .. (_cext_on and "gnu" or "c") .. _want_cstd) or ""
    local _cxx_stdflag = _want_cxxstd and (" -std=" .. (_cxxext_on and "gnu++" or "c++") .. _want_cxxstd) or ""
    -- gnu_std is emitted per-source by language below (never both on one line)
    local pic = ""
    local _pic_on = truthy(t.props.POSITION_INDEPENDENT_CODE) or truthy(S._get_tgt_var(R, t, "CMAKE_POSITION_INDEPENDENT_CODE"))
    if t.type == "SHARED" or t.type == "MODULE" then
      pic = " -fPIC"
    elseif _pic_on then
      if t.type == "EXECUTABLE" then pic = " -fPIE" else pic = " -fPIC" end
    end
    -- link closure
    local link_toks = {}
    link_closure(t, {}, link_toks, nil)
    -- NOTE: no dedupe: projects repeat libraries (a b a) for archive circularity
    local link_file_deps = {}
    for _, tok in ipairs(link_toks) do
      if tok:match("^%$%(.*_OUT%)$") or tok:find("%.so", 1, true) or tok:find("%.a", 1, true) then link_file_deps[#link_file_deps+1] = tok end
      local _pn = tostring(tok):match("^%$%((.*)_OUT%)$")
      if _pn and _post_stamps[_pn] then
        for _, _st in ipairs(_post_stamps[_pn]) do link_file_deps[#link_file_deps+1] = _st end
      end
    end
    -- POST_BUILD stamps of DEPENDS_ON targets (add_dependencies)
    -- must also gate this target output: the stamp copies derived
    -- headers (WebKit JSCBuiltins.h) that this target compiles
    -- against. Without it the compile races the copy.
    do
      local _raw = t.props.DEPENDS_ON or ""
      for _, _dd in ipairs(list_of(_raw)) do
        local _rn = resolve_target(tostring(_dd))
        if _rn and _post_stamps[_rn] then
          for _, _st in ipairs(_post_stamps[_rn]) do link_file_deps[#link_file_deps+1] = _st end
        end
      end
    end
    local linkopts = {}
    for _, x in ipairs(expand_tokens_for_target(_iface_linkopts or {}, t.name)) do linkopts[#linkopts+1] = x end
    for _, x in ipairs(expand_tokens_for_target(t.linkopts or {}, t.name)) do linkopts[#linkopts+1] = x end
    -- LINK_FLAGS property already routed into t.linkopts by set_target_properties (replace semantics)
    if t._dir_rec and t._dir_rec.link_opts then for _, x in ipairs(t._dir_rec.link_opts) do linkopts[#linkopts+1] = x end end
    local linkdirs = {}
    local _ld_seen = {}
    local _implicit_ld = { ["/lib"]=true, ["/lib64"]=true, ["/usr/lib"]=true, ["/usr/lib64"]=true }
    local function _add_ld(x)
      local xs = tostring(x)
      if xs == "" then return end
      local key = xs:gsub("/+$", "")
      if key == "" then key = "/" end
      if _implicit_ld[key] or _ld_seen[key] then return end
      _ld_seen[key] = true
      linkdirs[#linkdirs+1] = "-L" .. xs
    end
    for _, x in ipairs(t.linkdirs or {}) do _add_ld(x) end
    if t._dir_rec and t._dir_rec.link_libs then
      for _, x in ipairs(t._dir_rec.link_libs) do
        for _, part in ipairs(list_of(tostring(x))) do
          local _rr = resolve_target(part)
          if targets[_rr] and not targets[_rr].imported and targets[_rr].type ~= "INTERFACE" then
            link_toks[#link_toks+1] = "$(" .. _rr .. "_OUT)"
          elseif targets[_rr] and targets[_rr].imported then
            emit_imported_links(targets[_rr], part, link_toks, {})
          elseif part:sub(1,2) == "-l" or part:sub(1,1) == "-" or part:sub(1,1) == "$" or part:find("/", 1, true) or part:find("%.", 1, true) then
            link_toks[#link_toks+1] = part
          else
            link_toks[#link_toks+1] = "-l" .. part
          end
        end
      end
    end
    -- AUTOMOC header rules (sources pre-appended above)
    local automoc_out = {}
    if _target_automoc_on(t) and (t._mocs_unity ~= nil or (t._automoc_headers and #t._automoc_headers > 0) or (t._automoc_includes and #t._automoc_includes > 0)) then
      local moc_bin = R.get_var("QT_MOC_EXECUTABLE") or ""
      local moc_dep = ""
      do
        local _mt = nil
        for _, _mn in ipairs({"Qt5::moc", "Qt6::moc", "Qt::moc", "Qt4::moc"}) do
          local _rt = targets[resolve_target(_mn)]
          if _rt then _mt = _rt; break end
        end
        if _mt and _mt.props then
          local _mloc = _mt.props.IMPORTED_LOCATION or ""
          if _mloc == "" then for _k, _v in pairs(_mt.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then _mloc = _v; break end end end
          if _mloc ~= "" then
            local _lp = _mloc:gsub("^//+", "/")
            if file_exists(_lp) then moc_bin = _lp end
          elseif _mt.type == "EXECUTABLE" then
            if moc_bin == "" or not file_exists(tostring(moc_bin)) then
              moc_bin = target_out_abs(_mt)
              moc_dep = "$(" .. _mt.name .. "_OUT)"
            end
          end
        end
        local _mv = tostring(moc_bin)
        if _mv ~= "" and not _mv:find("/", 1, true) then
          local _mt0 = targets[resolve_target(_mv)]
          if _mt0 and _mt0.type == "EXECUTABLE" then
            moc_bin = target_out_abs(_mt0)
            moc_dep = "$(" .. _mt0.name .. "_OUT)"
          end
        end
      end
      if moc_bin == "" then
        local _qc = targets[resolve_target("Qt6::Core")] or targets[resolve_target("Qt5::Core")]
        local _qloc = _qc and _qc.props.IMPORTED_LOCATION or ""
        if _qloc == "" and _qc then
          for _k, _v in pairs(_qc.props) do if _k:match("^IMPORTED_LOCATION") and _v ~= "" then _qloc = _v; break end end
        end
        if _qc and _qloc ~= "" then
          local _bindir = dirname(dirname(_qloc:gsub("^//+", "/")))
          for _, _cand in ipairs({_bindir .. "/bin/moc", _bindir .. "/libexec/moc"}) do
            if file_exists(_cand) then moc_bin = _cand; break end
          end
        end
      end
      if moc_bin == "" then
        local _h = io.popen("command -v moc 2>/dev/null"); if _h then moc_bin = (_h:read("*l") or ""):gsub("%s+$", ""); _h:close() end
      end
      if t._autogen_dir then
        local _autogen_dir2 = t._autogen_dir or (t.dir_bin .. "/" .. t.name .. "_autogen")
        dir_incs[#dir_incs+1] = rel_or_abs(CFAKE_BUILDDIR, _autogen_dir2 .. "/include")
      end
      if moc_bin ~= "" then
        local _mocflags = ""
        for _, _d in ipairs(dir_incs) do if tostring(_d) ~= "" then _mocflags = _mocflags .. " -I" .. make_escape(rel_or_abs(builddir, norm_slash_dot(tostring(_d)))) end end
        for _, _d in ipairs(incs) do if tostring(_d) ~= "" and tostring(_d) ~= "." then _mocflags = _mocflags .. " -I" .. make_escape(rel_or_abs(builddir, norm_slash_dot(tostring(_d)))) end end
        for _, _d in ipairs(defs) do
          local _dt = tostring(_d)
          if _dt == "" then
          elseif _dt:sub(1,2) == "-D" or _dt:sub(1,2) == "-U" or _dt:sub(1,1) == "-" then _mocflags = _mocflags .. " " .. shell_quote_recipe(_dt)
          else _mocflags = _mocflags .. " " .. shell_quote_recipe("-D" .. _dt) end
        end
        local _unity_lines = {}
        local _autogen_dir = t._autogen_dir or (t.dir_bin .. "/" .. t.name .. "_autogen")
        for _, _hh in ipairs(t._automoc_headers) do
          local _mocout = rel_or_abs(CFAKE_BUILDDIR, _autogen_dir .. "/include/moc_" .. _hh.stem .. ".cpp")
          _unity_lines[#_unity_lines+1] = '#include "moc_' .. _hh.stem .. '.cpp"'
          automoc_out[#automoc_out+1] = _mocout
          mw(_mocout .. ": " .. rel_or_abs(builddir, _hh.header) .. (moc_dep ~= "" and (" " .. moc_dep) or "") .. "\n")
          mw("\t$(Q)mkdir -p " .. dirname(_mocout) .. "\n")
          mw("\t$(Q)" .. shell_quote(moc_bin) .. _mocflags .. " " .. shell_quote(rel_or_abs(builddir, _hh.header)) .. " -o " .. _mocout .. "\n\n")
        end
        if t._mocs_unity then
          local _unity_abs = t._mocs_unity
          if _unity_abs:sub(1,1) ~= "/" then _unity_abs = CFAKE_BUILDDIR .. "/" .. _unity_abs end
          do local _mh = io.popen("mkdir -p -- '" .. dirname(_unity_abs):gsub("'", "'\\''") .. "'"); if _mh then _mh:close() end end
          local _uf = assert(io.open(_unity_abs, "w"))
          _uf:write("// generated by cfake AUTOMOC unity\n")
          for _, _l in ipairs(_unity_lines) do _uf:write(_l .. "\n") end
          _uf:close()
        end
        for _, _mi in ipairs(t._automoc_includes or {}) do
          automoc_out[#automoc_out+1] = _mi.out
          mw(_mi.out .. ": " .. rel_or_abs(builddir, _mi.src) .. (moc_dep ~= "" and (" " .. moc_dep) or "") .. "\n")
          mw("\t$(Q)mkdir -p " .. dirname(_mi.out) .. "\n")
          mw("\t$(Q)" .. shell_quote(moc_bin) .. _mocflags .. " " .. shell_quote(rel_or_abs(builddir, _mi.src)) .. " -o " .. _mi.out .. "\n\n")
        end
        if #automoc_out > 0 then
          t._automoc_out = automoc_out
        end
      end
    end
    if _ep_on then _ep_t1 = _now(); _ep_head = _ep_head + (_ep_t1 - _ep_t0) end
    local _target_incflags = t._incflags_target
    if _target_incflags == nil then
      _target_incflags = ""
      local _seen_inc = {}
      local function _add_inc(d)
        local _ds = tostring(d)
        if _ds == "" then return end
        if _ds == "." then _ds = t.dir_src end
        if S._inc_is_implicit(_ds) then return end
        local _relp = rel_or_abs(builddir, norm_slash_dot(_ds))
        if _ds:sub(1, 2) == "//" and _ds:sub(1, 3) ~= "///" and _relp:sub(1, 1) == "/" and _relp:sub(1, 2) ~= "//" then _relp = "/" .. _relp end
        local _piece = " -I" .. make_escape(_relp)
        if not _seen_inc[_piece] then _seen_inc[_piece] = true; _target_incflags = _target_incflags .. _piece end
      end
      for _, d in ipairs(dir_incs) do _add_inc(d) end
      for _, d in ipairs(incs) do _add_inc(d) end
      t._incflags_target = _target_incflags
    end
    -- Real CMake has no implicit-include list for ASM, so system include
    -- aliases (e.g. /include) that C/CXX filtering removes still appear
    -- in ASM_INCLUDES.
    local _asm_incflags = t._asm_incflags_target
    if _asm_incflags == nil then
      _asm_incflags = ""
      local _seen_ainc = {}
      local function _add_ainc(d)
        local _ds = tostring(d)
        if _ds == "" then return end
        if _ds == "." then _ds = t.dir_src end
        local _relp = rel_or_abs(builddir, norm_slash_dot(_ds))
        if _ds:sub(1, 2) == "//" and _ds:sub(1, 3) ~= "///" and _relp:sub(1, 1) == "/" and _relp:sub(1, 2) ~= "//" then _relp = "/" .. _relp end
        local _piece = " -I" .. make_escape(_relp)
        if not _seen_ainc[_piece] then _seen_ainc[_piece] = true; _asm_incflags = _asm_incflags .. _piece end
      end
      for _, d in ipairs(dir_incs) do _add_ainc(d) end
      for _, d in ipairs(incs) do _add_ainc(d) end
      t._asm_incflags_target = _asm_incflags
    end
    local _target_defs = t._defflags_target
    if _target_defs == nil then
      _target_defs = ""
      local _seen_def = {}
      local function _add_def_piece(_piece)
        if _piece and _piece ~= "" and not _seen_def[_piece] then
          _seen_def[_piece] = true
          _target_defs = _target_defs .. " " .. _piece
        end
      end
      for _, d in ipairs(defs) do
        local _dt = tostring(d)
        if _dt ~= "" and _dt ~= "-D" and _dt ~= "-U" then
          if _dt:sub(1,2) == "-D" or _dt:sub(1,2) == "-U" then _add_def_piece(shell_quote_recipe(_dt))
          elseif _dt:sub(1,1) == "-" then _add_def_piece(shell_quote_recipe(_dt))
          elseif _dt:find("/", 1, true) and _dt:find("=", 1, true) == nil and _dt:sub(1,1) == "/" then
          else _add_def_piece(shell_quote_recipe("-D" .. _dt)) end
        end
      end
      t._defflags_target = _target_defs
    end
    local _direct_cache = {}
    -- A preprocessor directive must start its line. Scanning the whole
    -- file text instead picks up includes inside string literals
    -- (clang's NeonEmitter emits "#include <arm_bf16.h>"), which turns
    -- a generated header into a prerequisite of the tool that makes it.
    local function _scan_includes(txt)
      local _dn = {}
      for _line in tostring(txt):gmatch("[^\n]*") do
        local _q = _line:match("^%s*#%s*include%s*\"([^\"]+)\"")
        if _q then _dn[#_dn+1] = _q end
        local _a = _line:match("^%s*#%s*include%s*<([^>]+)>")
        if _a then _dn[#_dn+1] = _a end
      end
      return _dn
    end
    local function _direct_of_t(hp)
      local _dn = _direct_cache[hp]
      if not _dn then
        _dn = _scan_includes(hp)
        _direct_cache[hp] = _dn
      end
      return _dn
    end
    -- per-source rules
    for _, s in ipairs(t.sources or {}) do
      if _ep_on then _ep_nsrc = _ep_nsrc + 1 end
      local cls = classify_source(s)
      do
        local _spmap0 = R.source_props or {}
        local _sp0 = _norm_path_key(src_abs(t, s))
        local _pr0 = _spmap0[_sp0] or _spmap0[src_abs(t, s)]
        if _pr0 and _pr0.LANGUAGE then
          local _lg = tostring(_pr0.LANGUAGE):upper()
          if _lg == "CXX" then cls = "CXX" elseif _lg == "C" then cls = "C" end
        end
      end
      if (cls == "C" or cls == "CXX" or cls == "ASM") and not _header_only(t, s) and not (t._from_obj and t._from_obj[tostring(s)]) and not (t._emitted_obj and t._emitted_obj[obj_rel(t, s)]) then
        t._emitted_obj = t._emitted_obj or {}; t._emitted_obj[obj_rel(t, s)] = true
        local obj = obj_rel(t, s)
        local sp = src_abs(t, s)
        local odir = dirname(obj)
        local comp = host and (cls == "CXX" and "$(HOSTCXX)" or "$(HOSTCC)") or (cls == "CXX" and "$(CXX)" or "$(CC)")
        local uflags
        if cls == "CXX" then
          uflags = t._cxxflags_override and ("$(" .. t._cxxflags_override .. ")") or "$(CXXFLAGS)"
        else
          uflags = t._cflags_override and ("$(" .. t._cflags_override .. ")") or "$(CFLAGS)"
        end
        local incflags = _target_incflags
        local defflags = ""
        do
          S._genex_lang = cls
          local _raw_defs = t._raw_defs_once
          if _raw_defs == nil then
            _raw_defs = {}
            for _, _x in ipairs(t.defs_priv or {}) do _raw_defs[#_raw_defs+1] = _x end
            if t.props.COMPILE_DEFINITIONS and t.props.COMPILE_DEFINITIONS ~= "" then
              for _, _x in ipairs(split_top(t.props.COMPILE_DEFINITIONS, ";")) do if tostring(_x):find("$<", 1, true) then _raw_defs[#_raw_defs+1] = _x end end
            end
            for _, _x in ipairs(_iface_defs or {}) do _raw_defs[#_raw_defs+1] = _x end
            for _, _x in ipairs(dir_defs or {}) do _raw_defs[#_raw_defs+1] = _x end
            if _export_def ~= nil then _raw_defs[#_raw_defs+1] = _export_def end
            t._raw_defs_once = _raw_defs
          end
          local _has_genex = t._defs_has_genex
          if _has_genex == nil then
            _has_genex = false
            for _, _x in ipairs(_raw_defs) do if tostring(_x):find("$<", 1, true) then _has_genex = true; break end end
            t._defs_has_genex = _has_genex
          end
          if not _has_genex then
            defflags = _target_defs
          end
          local _use_defs = _has_genex and expand_tokens_for_target(_raw_defs, t.name) or defs
          local _seen_genex_defs = {}
          for _, d in ipairs(_has_genex and _use_defs or {}) do
            if tostring(d) ~= "" then
              -- A define is one argument even when its value holds spaces
              -- (quoted string values such as a timestamp). Splitting on
              -- whitespace here broke -DBUILD_TIMESTAMP="... ...".
              -- Unquoted multi-token flag strings still split: a token
              -- with a space and balanced quotes stays whole.
              local _ds = tostring(d)
              local _toks = {}
              do
                local _rest = _ds
                while _rest ~= "" do
                  local _sp = _rest:find("%s")
                  if not _sp then _toks[#_toks+1] = _rest; break end
                  local _head = _rest:sub(1, _sp - 1)
                  local _q = select(2, _head:gsub('"', '"'))
                  -- Join only when this token looks like -DNAME="... with
                  -- an opening quote and no closing quote yet. A stray
                  -- space after a colon in a genex result must still split.
                  if _q % 2 == 1 and _head:match('^%-?[%w_]+="') then
                    -- join forward until quotes balance
                    local _joined = _head
                    local _tail = _rest:sub(_sp + 1)
                    while _tail ~= "" do
                      local _sp2 = _tail:find("%s")
                      local _seg = _sp2 and _tail:sub(1, _sp2 - 1) or _tail
                      _joined = _joined .. " " .. _seg
                      local _qq = select(2, _joined:gsub('"', '"'))
                      _tail = _sp2 and _tail:sub(_sp2 + 1) or ""
                      if _qq % 2 == 0 then break end
                    end
                    _toks[#_toks+1] = _joined
                    _rest = _tail
                  else
                    _toks[#_toks+1] = _head
                    _rest = _rest:sub(_sp + 1)
                  end
                end
              end
              for _, _part in ipairs(_toks) do
                local _dt = _part
                local _piece = nil
                if _dt == "-D" or _dt == "-U" or _dt == "" then -- empty define artifact from genex expansion: skip
                elseif _dt:sub(1,2) == "-D" or _dt:sub(1,2) == "-U" then
                  -- Balanced-quote values stay inside outer double quotes
                  -- with inner quotes escaped (shell_quote does this).
                  -- A slash in the value is fine here: the token already
                  -- starts with -D, so it cannot be a leaked include path.
                  _piece = shell_quote_recipe(_dt)
                elseif _dt:sub(1,1) == "-" then _piece = shell_quote_recipe(_dt)
                elseif _dt:find("/", 1, true) and _dt:find("=", 1, true) == nil and _dt:sub(1,1) == "/" then -- include path leaked from CFLAGS list: already in incflags, drop
                else _piece = shell_quote_recipe("-D" .. _dt) end
                if _piece and not _seen_genex_defs[_piece] then
                  _seen_genex_defs[_piece] = true
                  defflags = defflags .. " " .. _piece
                end
              end
            end
          end
          S._genex_lang = nil
        end
        local optflags = ""
        do
          local _optcache = t._optflags_cache
          if _optcache and _optcache[cls] ~= nil then
            optflags = _optcache[cls]
          else
          S._genex_lang = cls
          do
            local _cfg = tostring(R.get_var("CMAKE_BUILD_TYPE") or ""):upper()
            if _cfg ~= "" and (_cfg == "DEBUG" or _cfg == "RELEASE" or _cfg == "RELWITHDEBINFO" or _cfg == "MINSIZEREL") then
              local _lang = (cls == "CXX") and "CXX" or ((cls == "ASM") and "ASM" or "C")
              local _cfk = "CMAKE_" .. _lang .. "_FLAGS_" .. _cfg
              local _cf = S._get_tgt_cfg(R, t, _cfk) or ""
              -- Upstream default applies when the variable reads empty.
              -- A script-set value replaces the default whole. The seed
              -- write above uses _scope_set so this read sees it.
              if _cf ~= "" then
                for _, _tok in ipairs(expand_tokens_for_target(list_of(_cf), t.name)) do
                  for _part in tostring(_tok):gmatch("%S+") do optflags = optflags .. " " .. _part end
                end
              end
            end
          end
          local _raw_opts = {}
          for _, _x in ipairs(t.opts_priv or {}) do _raw_opts[#_raw_opts+1] = _x end
          for _, _x in ipairs(_iface_opts or {}) do _raw_opts[#_raw_opts+1] = _x end
          for _, _x in ipairs(dir_opts or {}) do _raw_opts[#_raw_opts+1] = _x end
          local _has_genex = false
          for _, _x in ipairs(_raw_opts) do if tostring(_x):find("$<", 1, true) then _has_genex = true; break end end
          if _has_genex then
            for _, o in ipairs(expand_tokens_for_target(_raw_opts, t.name)) do optflags = optflags .. " " .. tostring(o) end
            -- SHELL: prefix handling: expand_tokens returns literal "-Xclang" etc tokens already split by list_of on ; and spaces? genex result may contain spaces: split.
            local _split = {}
            for _tok in optflags:gmatch("%S+") do _split[#_split+1] = _tok end
            optflags = ""
            for _, _tok in ipairs(_split) do optflags = optflags .. " " .. _tok end
          else
            for _, o in ipairs(opts) do optflags = optflags .. " " .. tostring(o) end
          end
          S._genex_lang = nil
          do
            local _vis_preset = nil
            if cls == "CXX" then
              _vis_preset = t.props.CXX_VISIBILITY_PRESET or S._get_tgt_var(R, t, "CMAKE_CXX_VISIBILITY_PRESET")
            elseif cls == "C" then
              _vis_preset = t.props.C_VISIBILITY_PRESET or S._get_tgt_var(R, t, "CMAKE_C_VISIBILITY_PRESET")
            end
            if S._is_rope(_vis_preset) then _vis_preset = S._rope_flat(_vis_preset) end
            if _vis_preset ~= nil and tostring(_vis_preset) ~= "" and tostring(_vis_preset) ~= "default" then
              optflags = optflags .. " -fvisibility=" .. tostring(_vis_preset)
            end
            if cls == "CXX" then
              local _vh = t.props.VISIBILITY_INLINES_HIDDEN
              if _vh == nil then _vh = S._get_tgt_var(R, t, "CMAKE_VISIBILITY_INLINES_HIDDEN") end
              if truthy(_vh) then optflags = optflags .. " -fvisibility-inlines-hidden" end
            end
          end
          do
            local _seen_opt = {}
            local _out_opt = {}
            for _tok in optflags:gmatch("%S+") do
              if not _seen_opt[_tok] then _seen_opt[_tok] = true; _out_opt[#_out_opt+1] = _tok end
            end
            optflags = #_out_opt > 0 and (" " .. table.concat(_out_opt, " ")) or ""
          end
          if not _optcache then _optcache = {}; t._optflags_cache = _optcache end
          _optcache[cls] = optflags
          end
        end
        if cls == "CXX" and _pch_rel ~= nil then
          local _skip_pch = false
          do
            local _spm_p = R.source_props or {}
            local _cands_p = {_norm_path_key(sp), sp, tostring(s), _norm_path_key(tostring(s))}
            local _seen_p = {}
            for _, _cp in ipairs(_cands_p) do
              local _pp = _spm_p[_cp]
              if _pp and not _seen_p[_cp] then
                _seen_p[_cp] = true
                if truthy(_pp.SKIP_PRECOMPILE_HEADERS) then _skip_pch = true end
              end
            end
          end
          if not _skip_pch and tostring(s):match("_autogen/mocs_compilation%.cpp$") then
            local _has_real_cxx = false
            for _, _sx in ipairs(t.sources or {}) do
              local _cx = classify_source(_sx)
              if (_cx == "C" or _cx == "CXX") and not tostring(_sx):match("_autogen/mocs_compilation%.cpp$") then
                local _ax = src_abs(t, _sx)
                local _rx = rel_or_abs(builddir, _ax)
                local _px = (R.source_props or {})[_norm_path_key(_ax)] or (R.source_props or {})[_ax]
                if not generated[_rx] and not (_px and truthy(_px.GENERATED)) then
                  _has_real_cxx = true
                  break
                end
              end
            end
            if not _has_real_cxx then _skip_pch = true end
          end
          if not _skip_pch then
            optflags = optflags .. " -Winvalid-pch -include " .. make_escape(_pch_rel)
          end
        end
        do
          local _spmap = R.source_props or {}
          local _cands = {_norm_path_key(sp), sp, tostring(s), _norm_path_key(tostring(s))}
          local _seen_sp = {}
          for _, _cand in ipairs(_cands) do
            local _props = _spmap[_cand]
            if _props and not _seen_sp[_cand] then
              _seen_sp[_cand] = true
              local _cf = _props.COMPILE_FLAGS or _props.COMPILE_OPTIONS or ""
              if _cf ~= "" then
                S._genex_lang = cls
                for _part in tostring(_cf):gmatch("[^; \t]+") do
                  local _ex = expand_genex_in_string(_part, t.name)
                  for _tok in tostring(_ex):gmatch("%S+") do optflags = optflags .. " " .. _tok end
                end
                S._genex_lang = nil
              end
              local _cd = _props.COMPILE_DEFINITIONS or ""
              if _cd ~= "" then
                S._genex_lang = cls
                local _cd_expanded = {}
                for _, _part in ipairs(list_of(_cd)) do _cd_expanded[#_cd_expanded+1] = expand_genex_in_string(tostring(_part), t.name) end
                S._genex_lang = nil
                for _, _part in ipairs(_cd_expanded) do
                  local _dt = tostring(_part)
                  if _dt:sub(1,2) == "-D" or _dt:sub(1,2) == "-U" then defflags = defflags .. " " .. shell_quote(_dt)
                  elseif _dt:sub(1,1) == "-" then defflags = defflags .. " " .. shell_quote(_dt)
                  else defflags = defflags .. " -D" .. shell_quote(_dt) end
                end
              end
            end
          end
        end
        -- generated headers this source actually includes (header scan; blanket deps create generator cycles)
        local _ep_o0 = _ep_on and _now() or 0
        local _own_genouts = t._own_genouts
        if not _own_genouts then
          _own_genouts = {}
          -- Co-output map: generated file -> other files from the
          -- same custom command. A generated .cpp does not exist
          -- at configure time, so the header scan below cannot see
          -- its #include lines. Its sibling header (same OUTPUT
          -- rule) must still gate the object, or the compile races
          -- the generator (WebKit messages receiver/header pair).
          local _co_map = {}
          local function _co_add(_c, _outs)
            local _rels = {}
            for _, _oo in ipairs(_outs) do _rels[#_rels+1] = rel_or_abs(builddir, _oo) end
            for _, _r1 in ipairs(_rels) do
              local _lst = _co_map[_r1]
              if not _lst then _lst = {}; _co_map[_r1] = _lst end
              for _, _r2 in ipairs(_rels) do
                if _r2 ~= _r1 then _lst[#_lst+1] = _r2 end
              end
            end
          end
          for _, _c in ipairs(R.customs or {}) do
            if _c.kind == "output" then
              local _segs3 = _c.segments
              if not _segs3 or #_segs3 == 0 then _segs3 = {_c.command} end
              for _, _sg in ipairs(_segs3) do
                if _sg and _sg[1] and resolve_target(expand_all(tostring(_sg[1]), nil)) == t.name then
                  for _, _o in ipairs(_c.outputs or {}) do
                    local _oo = tostring(_o)
                    if _oo:sub(1,1) ~= "/" then _oo = (_c.dir and _c.dir.bin or builddir) .. "/" .. _oo end
                    _own_genouts[rel_or_abs(builddir, _oo)] = true
                  end
                end
              end
              local _all = {}
              for _, _o in ipairs(_c.outputs or {}) do
                local _oo = tostring(_o)
                if _oo:sub(1,1) ~= "/" then _oo = (_c.dir and _c.dir.bin or builddir) .. "/" .. _oo end
                _all[#_all+1] = _oo
              end
              for _, _o in ipairs(_c.byproducts or {}) do
                local _oo = tostring(_o)
                if _oo:sub(1,1) ~= "/" then _oo = (_c.dir and _c.dir.bin or builddir) .. "/" .. _oo end
                _all[#_all+1] = _oo
              end
              if #_all > 1 then _co_add(_c, _all) end
            elseif _c.kind == "target" then
              local _all = {}
              for _, _o in ipairs(_c.byproducts or {}) do
                local _oo = tostring(_o)
                if _oo:sub(1,1) ~= "/" then _oo = (_c.dir and _c.dir.bin or builddir) .. "/" .. _oo end
                _all[#_all+1] = _oo
              end
              if #_all > 1 then _co_add(_c, _all) end
            end
          end
          t._own_genouts = _own_genouts
          t._co_genouts = _co_map
        end
        if _ep_on then _ep_own = _ep_own + (_now() - _ep_o0) end
        local gdeps = ""
        do
          local _ep_r0 = _ep_on and _now() or 0
          local _srcdata = read_all(sp) or ""
          if _ep_on then _ep_read = _ep_read + (_now() - _ep_r0) end
          local _incnames = {}
          for _, _inc in ipairs(_scan_includes(_srcdata)) do _incnames[_inc] = true end
          local _ep_g0 = _ep_on and _now() or 0
          local _tsrc_gen = t._tsrc_gen_set
          if not _tsrc_gen then
            _tsrc_gen = {}
            for _, _ts in ipairs(t.sources or {}) do
              local _tsa = tostring(_ts)
              if _tsa:sub(1,1) ~= "/" then _tsa = t.dir_bin .. "/" .. _tsa end
              _tsrc_gen[rel_or_abs(builddir, _tsa)] = true
            end
            t._tsrc_gen_set = _tsrc_gen
          end
          if _ep_on then _ep_tgt = _ep_tgt + (_now() - _ep_g0) end
          _hdr_cache = _hdr_cache or {}
          -- transitive local-header includes (bounded fixpoint, memoized per target+header)
          do
            local _canddirs = {t.dir_src, t.dir_bin}
            for _, _d in ipairs(dir_incs) do _canddirs[#_canddirs+1] = tostring(_d) end
            for _, _d in ipairs(incs) do if tostring(_d):sub(1,1) == "/" then _canddirs[#_canddirs+1] = tostring(_d) end end
            _hdr_direct = _hdr_direct or {}
            _hdr_closure = _hdr_closure or {}
            _hdr_memo = _hdr_memo or {}
            local _tcache = _hdr_closure[t.name]
            if not _tcache then _tcache = {}; _hdr_closure[t.name] = _tcache end
            local _tmemo = _hdr_memo[t.name]
            if not _tmemo then _tmemo = {}; _hdr_memo[t.name] = _tmemo end
            local _resolve_cache = t._resolve_cache
            if not _resolve_cache then _resolve_cache = {}; t._resolve_cache = _resolve_cache end
            local function _resolve_inc(inc, canddirs)
              local _hit = _resolve_cache[inc]
              if _hit ~= nil then return _hit ~= false and _hit or nil end
              local _ep_r0r = _ep_on and _now() or 0
              local _rr = nil
              local _gh = _gen_by_suffix[inc]
              if _gh then
                _rr = _gh:sub(1,1) == "/" and _gh or (builddir .. "/" .. _gh)
              else
                for _, _canddir in ipairs(canddirs) do
                  local _hpath = _canddir .. "/" .. inc
                  local _hp = read_all(_hpath)
                  if _hp ~= nil then _rr = _hpath; break end
                end
              end
              if _ep_on then _ep_hresolve = _ep_hresolve + (_now() - _ep_r0r) end
              _resolve_cache[inc] = _rr or false
              return _rr
            end
            local function _resolve(inc)
              local _m = _tmemo[inc]
              if _m ~= nil then return _m ~= false and _m or nil end
              local _r = _resolve_inc(inc, _canddirs)
              _tmemo[inc] = _r or false
              return _r
            end
            local _fwd_src_cache = nil
            local function _direct_of(hpath, hp)
              local _txt = hp or read_all(hpath)
              if _txt == nil or _txt == "" then
                -- Generated forwarding headers do not exist at
                -- configure time. Their include closure is the
                -- closure of the source original (WebKit copies
                -- headers verbatim). Ask the producing custom
                -- command for the copy source: OUTPUT dst with
                -- COMMAND ... copy SRC dst (CMAKE_COMMAND -E copy
                -- or plain cp). Without this, transitive deps past
                -- a forwarding header vanish (wtf/ExportMacros.h
                -- via JSExportMacros.h) and objects race the copy.
                if not _fwd_src_cache then
                  _fwd_src_cache = {}
                  for _, _c in ipairs(R.customs or {}) do
                    if _c.kind == "output" then
                      local _segs = _c.segments
                      if not _segs or #_segs == 0 then _segs = _c.command and {_c.command} or {} end
                      for _, _sg in ipairs(_segs) do
                        if _sg then
                          for _ai = 1, #_sg - 1 do
                            local _a = tostring(_sg[_ai] or "")
                            local _b = tostring(_sg[_ai + 1] or "")
                            if _a == "copy" or _a == "copy_if_different" then
                              local _src = expand_all(_b, nil)
                              local _dst = expand_all(tostring(_sg[_ai + 2] or ""), nil)
                              if _src ~= "" and _dst ~= "" then
                                local _d = _dst
                                if _d:sub(1,1) ~= "/" then _d = ((_c.dir and _c.dir.bin) or builddir) .. "/" .. _d end
                                local _s = _src
                                if _s:sub(1,1) ~= "/" then _s = ((_c.dir and _c.dir.src) or t.dir_src) .. "/" .. _s end
                                _fwd_src_cache[_norm_path_key(_d)] = _s
                                _fwd_src_cache[rel_or_abs(builddir, _d)] = _s
                              end
                            end
                          end
                        end
                      end
                    end
                  end
                end
                local _osrc = _fwd_src_cache[_norm_path_key(hpath)] or _fwd_src_cache[rel_or_abs(builddir, hpath)]
                if _osrc then _txt = read_all(_osrc) end
                if (_txt == nil or _txt == "") then
                  -- Fallback: strip ForwardingHeaders and probe
                  -- candidate dirs (verbatim copies without a
                  -- recorded copy command).
                  local _rel = hpath
                  if _rel:sub(1, #builddir + 1) == builddir .. "/" then _rel = _rel:sub(#builddir + 2) end
                  local _stripped = _rel:match("^.-/ForwardingHeaders/(.+)$") or _rel:match("^ForwardingHeaders/(.+)$")
                  if _stripped then
                    for _, _cd in ipairs(_canddirs) do
                      local _ot = read_all(_cd .. "/" .. _stripped)
                      if _ot ~= nil and _ot ~= "" then _txt = _ot; break end
                    end
                  end
                end
              end
              return _direct_of_t(_txt or "")
            end
            local function _closure_names(hpath, hp)
              local _c = _tcache[hpath]
              if _c then return _c end
              if not _gen_by_suffix[hpath] and not _gen_by_base[basename(hpath)] and not generated[rel_or_abs(builddir, hpath)] then
                local _found = false
                for _, _cd in ipairs(_canddirs) do
                  if hpath == _cd or hpath:sub(1, #_cd + 1) == _cd .. "/" then _found = true; break end
                end
                if not _found then
                  _c = {}
                  _tcache[hpath] = _c
                  return _c
                end
              end
              _c = {}
              -- Stack entries carry the including file so quoted
              -- includes resolve next to it first (compiler rule).
              -- Without this, a unity .cpp in sub/ that includes
              -- "Local.h" never resolves when sub/ is not itself an
              -- -I dir (WebKit URLParser.cpp -> Logging.h works only
              -- because platform/ is an -I dir; the general quoted
              -- rule needs the file dir). Angle includes keep the
              -- -I search via _resolve_inc fallback.
              local _stack = {}
              for _, _i2 in ipairs(_direct_of(hpath, hp)) do _stack[#_stack+1] = {_i2, hpath} end
              while #_stack > 0 do
                local _ent = table.remove(_stack)
                local _n, _from = _ent[1], _ent[2]
                if not _c[_n] then
                  _c[_n] = true
                  local _p2 = nil
                  if _from then
                    local _cand = dirname(_from) .. "/" .. _n
                    if read_all(_cand) ~= nil then _p2 = _cand end
                    if not _p2 then _p2 = _gen_by_suffix[_n] and ((_gen_by_suffix[_n]:sub(1,1) == "/") and _gen_by_suffix[_n] or (builddir .. "/" .. _gen_by_suffix[_n])) or nil end
                  end
                  if not _p2 then _p2 = _resolve(_n) end
                  if _p2 then
                    local _sub = _tcache[_p2]
                    if _sub then
                      for _k in pairs(_sub) do _c[_k] = true end
                    else
                      for _, _i3 in ipairs(_direct_of(_p2, read_all(_p2))) do _stack[#_stack+1] = {_i3, _p2} end
                    end
                  end
                end
              end
              _tcache[hpath] = _c
              return _c
            end
            local _init = {}
            for _k in pairs(_incnames) do _init[#_init+1] = _k end
            local _ep_c0 = _ep_on and _now() or 0
            for _, _inc in ipairs(_init) do
              local _sr = _resolve(_inc)
              if _sr then
                for _k in pairs(_closure_names(_sr, read_all(_sr))) do _incnames[_k] = true end
              end
            end
            if _ep_on then _ep_hclosure = _ep_hclosure + (_now() - _ep_c0) end
          end
          do
            local _gseen = {}
            local _gparts = {}
            for _incn in pairs(_incnames) do
              local _lst = _gen_by_base[basename(_incn)]
              if _lst then
                -- Same-basename generated headers in several dirs
                -- (mysql lex_token.h in sql/ and libmysqld/): the
                -- quoted include resolves to the including source's
                -- own binary dir first. Prefer same-dir matches;
                -- only fall back to all matches when none is local.
                local _local = {}
                for _, _g in ipairs(_lst) do
                  local _gd2 = _g:sub(1,1) == "/" and dirname(_g) or (builddir .. "/" .. dirname(_g))
                  if _gd2 == t.dir_bin or _gd2 == dirname(sp) then _local[#_local+1] = _g end
                end
                local _use = #_local > 0 and _local or _lst
                for _, _g in ipairs(_use) do
                  if not _own_genouts[_g] and not _gseen[_g] then _gseen[_g] = true; _gparts[#_gparts+1] = _g end
                end
              end
            end
            for _g in pairs(_tsrc_gen) do
              if generated[_g] and not _own_genouts[_g] and not _gseen[_g] then _gseen[_g] = true; _gparts[#_gparts+1] = _g end
            end
            -- Co-outputs of this source file itself: sibling files
            -- from the same custom command gate this object.
            local _sp_rel_co = rel_or_abs(builddir, sp)
            local _co_lst = (t._co_genouts and t._co_genouts[_sp_rel_co]) or nil
            if _co_lst then
              for _, _g in ipairs(_co_lst) do
                if not _gseen[_g] then _gseen[_g] = true; _gparts[#_gparts+1] = _g end
              end
            end
            if #_gparts > 0 then gdeps = " " .. table.concat(_gparts, " ") end
          end
        end
        -- OBJECT_DEPENDS source property: explicit object-level deps
        -- (mysql sql_yacc.cc -> lex_token.h). Resolve each entry:
        -- generated outputs keep their relative spelling (they have
        -- rules); absolute build paths relativize; source files keep
        -- their path. Entries without rules and without files are
        -- dropped rather than breaking the build with a phantom
        -- prerequisite (oracle creates a dummy rule for them).
        do
          local _spmap_od = R.source_props or {}
          local _od_parts = {}
          local _od_seen = {}
          local _od_cands = {_norm_path_key(sp), sp, tostring(s), _norm_path_key(tostring(s))}
          for _, _cand_od in ipairs(_od_cands) do
            local _pr_od = _spmap_od[_cand_od]
            if _pr_od and _pr_od.OBJECT_DEPENDS and not _od_seen[_cand_od] then
              _od_seen[_cand_od] = true
              for _, _d_od in ipairs(list_of(tostring(_pr_od.OBJECT_DEPENDS))) do
                local _dd = tostring(_d_od)
                local _rel = rel_or_abs(builddir, _dd)
                if generated[_rel] then
                  if not _od_seen["g:" .. _rel] then _od_seen["g:" .. _rel] = true; _od_parts[#_od_parts+1] = _rel end
                elseif _dd:sub(1,1) == "/" and generated[_dd] then
                  if not _od_seen["g:" .. _dd] then _od_seen["g:" .. _dd] = true; _od_parts[#_od_parts+1] = _dd end
                elseif file_exists(_dd) or file_exists(_rel) then
                  local _use = file_exists(_rel) and _rel or _dd
                  if not _od_seen["f:" .. _use] then _od_seen["f:" .. _use] = true; _od_parts[#_od_parts+1] = _use end
                end
                -- else: phantom dep with no rule and no file: drop
              end
            end
          end
          if #_od_parts > 0 then gdeps = gdeps .. " " .. table.concat(_od_parts, " ") end
        end
        local _odeps = deps_on_str(t)
        local _amoc = ""
        if t._automoc_out then _amoc = " " .. table.concat(t._automoc_out, " ") end
        -- Generated sources: emit the builddir-relative spelling too, so
        -- make finds the byproduct rule (absolute = relative when run in
        -- the build dir). Both spellings name the same file.
        local _sp_rel = rel_or_abs(builddir, sp)
        local _sp_disp = sp
        if _sp_rel ~= sp and generated[_sp_rel] then
          -- keep absolute for -c, add relative as order-only dep below via gdeps
        end
        local _sp_first = _sp_rel
        -- POST_BUILD stamps of linked/DEPENDS_ON targets gate
        -- compilation too (forwarded derived headers race).
        local _pstamps = ""
        do
          local _seen_ps = {}
          local _collect_ps = function(_pn) if _pn and _post_stamps[_pn] then for _, _st in ipairs(_post_stamps[_pn]) do if not _seen_ps[_st] then _seen_ps[_st] = true; _pstamps = _pstamps .. " " .. _st end end end end
          for _, _lb in ipairs(t.link_libs or {}) do _collect_ps(resolve_target(tostring(_lb):match("^%$<LINK_ONLY:(.*)>$") or tostring(_lb))) end
          for _, _dd in ipairs(list_of(t.props.DEPENDS_ON or "")) do _collect_ps(resolve_target(tostring(_dd))) end
          -- Transitive: compile needs POST stamps of every linked
          -- target in the closure (WebCore links JavaScriptCore
          -- only via WebKit, whose link comes after WebCore objects).
          do
            local _seen_t = {}; local _stk = {}
            for _, _lb in ipairs(t.link_libs or {}) do _stk[#_stk+1] = tostring(_lb) end
            for _, _dd in ipairs(list_of(t.props.DEPENDS_ON or "")) do _stk[#_stk+1] = tostring(_dd) end
            while #_stk > 0 do
              local _ln = table.remove(_stk)
              local _lo = _ln:match("^%$<LINK_ONLY:(.*)>$") or _ln
              local _rt = targets[resolve_target(_lo)]
              if _rt and not _seen_t[_rt.name] then
                _seen_t[_rt.name] = true
                _collect_ps(_rt.name)
                for _, _sub in ipairs(_rt.link_libs or {}) do _stk[#_stk+1] = tostring(_sub) end
                for _, _dd2 in ipairs(list_of(_rt.props.DEPENDS_ON or "")) do _stk[#_stk+1] = tostring(_dd2) end
              end
            end
          end
        end
        mw(obj .. ": " .. _sp_first .. " | " .. (odir ~= "." and odir or "") .. gdeps .. " " .. _odeps .. _amoc .. _pstamps .. "\n")
        mw("\t$(Q)mkdir -p " .. odir .. "\n")
        local _src_std = (cls == "CXX") and _cxx_stdflag or ((cls == "C") and _c_stdflag or "")
        local _tag = (cls == "CXX") and "CXX" or ((cls == "C") and "CC" or "ASM")
        mw("\t$(ECHO) [" .. _tag .. "] " .. obj .. "\n")
        if cls == "ASM" then
          -- ASM_NASM (nasm/yasm) and plain ASM (as/cc) need their own
          -- assembler invocation. Oracle: nasm -f elf64 -DARCH_X86_64=1
          -- -I<srcdir> -DPIC ... -o obj src.asm. Determine the flavour
          -- from the variables enable_language/check_language set.
          local _nasm = R.get_var("CMAKE_ASM_NASM_COMPILER") or R.get_var("ASM_NASM_COMPILER") or ""
          local _asmc = R.get_var("CMAKE_ASM_COMPILER") or R.get_var("ASM_COMPILER") or ""
          local _fmt = ""
          local _proc = (R.get_var("CMAKE_SYSTEM_PROCESSOR") or ""):lower()
          do
            if _proc == "x86_64" or _proc == "amd64" then _fmt = "elf64"
            elseif _proc == "i386" or _proc == "i486" or _proc == "i586" or _proc == "i686" or _proc == "x86" then _fmt = "elf32"
            elseif _proc == "aarch64" or _proc == "arm64" then _fmt = "elf64"
            elseif _proc == "arm" then _fmt = "elf32" end
          end
          if _nasm ~= "" and _nasm ~= "CMAKE_ASM_NASM_COMPILER-NOTFOUND" then
            local _nflags = " -f " .. (_fmt ~= "" and _fmt or "elf64")
            local _user_nasm = tostring(S._get_tgt_cfg(R, t, "CMAKE_ASM_NASM_FLAGS") or ""):gsub(";", " ")
            do
              local _lcfg = tostring(R.get_var("CMAKE_BUILD_TYPE") or ""):upper()
              if (_lcfg == "DEBUG" or _lcfg == "RELEASE" or _lcfg == "RELWITHDEBINFO" or _lcfg == "MINSIZEREL") then
                local _cv = tostring(S._get_tgt_cfg(R, t, "CMAKE_ASM_NASM_FLAGS_" .. _lcfg) or ""):gsub(";", " ")
                if _cv ~= "" then _user_nasm = (_user_nasm ~= "" and (_user_nasm .. " ") or "") .. _cv end
              end
            end
            if _user_nasm ~= "" then _nflags = _nflags .. " " .. _user_nasm end
            -- nasm takes -D defines and -I includes only. Compiler
            -- flags (-fPIC, -std=..., warnings) must not reach it:
            -- nasm reads -fPIC as an output-format request. Filter
            -- defflags to -D/-U tokens; incflags is already -I only.
            local _nasmdefs = ""
            for _tok in defflags:gmatch("%S+") do
              if _tok:sub(1,2) == "-D" or _tok:sub(1,2) == "-U" then _nasmdefs = _nasmdefs .. " " .. _tok end
            end
            if not _user_nasm:find("-DPIC", 1, true) and not _nasmdefs:find("-DPIC", 1, true) and (pic ~= "" or t.type == "OBJECT") then
              _nasmdefs = _nasmdefs .. " -DPIC"
            end
            -- x265-style ASM_NASM_FLAGS: BIT_DEPTH mirrors X265_DEPTH.
            -- Generic: pass -DBIT_DEPTH=<n> when a depth define exists.
            do
              local _bd = _nasmdefs:match("%-DX265_DEPTH=(%d+)") or _nasmdefs:match("%-DBIT_DEPTH=(%d+)")
              if _bd and not _nasmdefs:find("%-DBIT_DEPTH=", 1, true) then _nasmdefs = _nasmdefs .. " -DBIT_DEPTH=" .. _bd end
            end
            -- Add the source file directory as an include dir only when
            -- the project did not already provide it in its NASM flags.
            local _srcdir_inc = ""
            local _sdabs = dirname(sp)
            if not _user_nasm:find(_sdabs, 1, true) then
              _srcdir_inc = " -I" .. shell_quote(rel_or_abs(builddir, _sdabs))
            end
            local _nasm_tpl = S._get_tgt_var(R, t, "CMAKE_ASM_NASM_COMPILE_OBJECT")
            if _nasm_tpl and tostring(_nasm_tpl) ~= "" then
              local _cmd = tostring(_nasm_tpl)
              local _cfgname = tostring(R.get_var("CMAKE_BUILD_TYPE") or "")
              local _arg1 = tostring(S._get_tgt_var(R, t, "CMAKE_ASM_NASM_COMPILER_ARG1") or "")
              local _nasm_cmd = S.shell_quote_cmd(_nasm)
              if _arg1 ~= "" then _nasm_cmd = _nasm_cmd .. " " .. _arg1 end
              _cmd = _cmd:gsub("<CMAKE_ASM_NASM_COMPILER>", _nasm_cmd)
              _cmd = _cmd:gsub("<OBJECT>", obj)
              _cmd = _cmd:gsub("<SOURCE>", shell_quote(_sp_rel))
              _cmd = _cmd:gsub("<DEFINES>", defflags or "")
              _cmd = _cmd:gsub("<INCLUDES>", _asm_incflags or "")
              _cmd = _cmd:gsub("<FLAGS>", _user_nasm or "")
              _cmd = _cmd:gsub("<CONFIGURATION>", _cfgname)
              mw("\t$(Q)" .. _cmd .. "\n")
            else
              mw("\t$(Q)" .. S.shell_quote_cmd(_nasm) .. _nflags .. _nasmdefs .. _asm_incflags .. _srcdir_inc .. " -o " .. obj .. " " .. shell_quote(_sp_rel) .. "\n")
            end
          elseif _asmc ~= "" and _asmc ~= "CMAKE_ASM_COMPILER-NOTFOUND" then
            -- Plain ASM driven by the C compiler (mono/btls preset,
            -- boringssl .S): oracle uses cc with ASM_DEFINES,
            -- ASM_INCLUDES and ASM_FLAGS only. CFLAGS/CXXFLAGS would
            -- add -std/-W flags the assembler driver rejects only in
            -- part, and bare `as` rejects -D outright. Emit cc form
            -- when the assembler is a C compiler, bare-as form with
            -- -Wa translations when it is literally `as`.
            local _asmflags_live = R.get_var("CMAKE_ASM_FLAGS") or ""
            local _is_cc = (_asmc == (R.get_var("CMAKE_C_COMPILER") or "")) or (_asmc == ((S.tc and S.tc.CC) or "")) or (_asmc:match("gcc$") ~= nil) or (_asmc:match("/cc$") ~= nil) or (_asmc:match("/gcc$") ~= nil)
            if _is_cc then
              local _aflags = optflags .. pic
              if _asmflags_live ~= "" then _aflags = _aflags .. " " .. _asmflags_live end
              mw("\t$(Q)" .. S.shell_quote_cmd(_asmc) .. defflags .. _asm_incflags .. _aflags .. " -c " .. shell_quote(_sp_rel) .. " -o " .. obj .. "\n")
            else
              mw("\t$(Q)" .. S.shell_quote_cmd(_asmc) .. " $(CPPFLAGS) " .. uflags .. defflags .. _asm_incflags .. optflags .. pic .. " -c " .. shell_quote(_sp_rel) .. " -o " .. obj .. "\n")
            end
          else
            mw("\t$(Q)" .. comp .. " $(CPPFLAGS) " .. uflags .. _src_std .. pic .. optflags .. defflags .. _asm_incflags .. " -c " .. shell_quote(_sp_rel) .. " -o " .. obj .. "\n")
          end
        else
          mw("\t$(Q)" .. comp .. " $(CPPFLAGS) " .. uflags .. _src_std .. pic .. optflags .. defflags .. incflags .. " -c " .. shell_quote(_sp_rel) .. " -o " .. obj .. "\n")
        end
        cc_entry(t, obj, sp)
      end
    end
    local _link_cfg_flags = ""
    do
      local _lcfg = tostring(R.get_var("CMAKE_BUILD_TYPE") or ""):upper()
      if (_lcfg == "DEBUG" or _lcfg == "RELEASE" or _lcfg == "RELWITHDEBINFO" or _lcfg == "MINSIZEREL") then
        local _llang = is_cxx_t and "CXX" or "C"
        local _lcf = S._get_tgt_cfg(R, t, "CMAKE_" .. _llang .. "_FLAGS_" .. _lcfg) or ""
        if _lcf ~= "" then
          for _, _tok in ipairs(expand_tokens_for_target(list_of(_lcf), t.name)) do
            for _part in tostring(_tok):gmatch("%S+") do _link_cfg_flags = _link_cfg_flags .. " " .. _part end
          end
        end
      end
    end
    local _lkvar = (t.type == "SHARED" and "CMAKE_SHARED_LINKER_FLAGS") or (t.type == "MODULE" and "CMAKE_MODULE_LINKER_FLAGS") or "CMAKE_EXE_LINKER_FLAGS"
    local _lk_toks = {}
    local function _add_link_flag_tokens(val)
      if val == nil then return end
      if S._is_rope(val) then val = S._rope_flat(val) end
      for _, _x in ipairs(expand_tokens_for_target(list_of(val), t.name)) do
        for _part in tostring(_x):gmatch("%S+") do _lk_toks[#_lk_toks+1] = _part end
      end
    end
    _add_link_flag_tokens(S._get_tgt_cfg(R, t, _lkvar))
    do
      local _lcfg2 = tostring(R.get_var("CMAKE_BUILD_TYPE") or ""):upper()
      if (_lcfg2 == "DEBUG" or _lcfg2 == "RELEASE" or _lcfg2 == "RELWITHDEBINFO" or _lcfg2 == "MINSIZEREL") then
        _add_link_flag_tokens(S._get_tgt_cfg(R, t, _lkvar .. "_" .. _lcfg2))
      end
    end
    local _link_ldflags = table.concat(_lk_toks, " ")
    local _link_shared_flag = (t.type == "SHARED" or t.type == "MODULE") and " -fPIC" or ""
    local _link_uflags
    if is_cxx_t then
      _link_uflags = t._cxxflags_override and ("$(" .. t._cxxflags_override .. ")") or "$(CXXFLAGS)"
    else
      _link_uflags = t._cflags_override and ("$(" .. t._cflags_override .. ")") or "$(CFLAGS)"
    end
    local _link_cxxflags = " " .. _link_uflags
    local function _make_rpath_escape(v)
      return (tostring(v):gsub("%$", "\\$$") )
    end
    local function _norm_rpath_dir(d)
      if S._cm_collapse_abs then return S._cm_collapse_abs(tostring(d)) end
      return tostring(d)
    end
    local function build_rpath_flag()
      local function _tv(name)
        if t.props[name] ~= nil then return t.props[name] end
        if t._init_vars and t._init_vars[name] ~= nil then return t._init_vars[name] end
        return R.get_var(name) or ""
      end
      if truthy(_tv("CMAKE_SKIP_RPATH")) or truthy(_tv("CMAKE_SKIP_BUILD_RPATH")) then return "" end
      local dirs = {}
      local seen_r = {}
      local function add_r(d) if d and d ~= "" and not seen_r[d] then seen_r[d] = true; dirs[#dirs+1] = d end end
      local _bwirp = truthy(_tv("BUILD_WITH_INSTALL_RPATH")) or truthy(_tv("CMAKE_BUILD_WITH_INSTALL_RPATH"))
      local _link_dirs = {}
      local _link_seen = {}
      local function add_ldir(d) if d and d ~= "" and not _link_seen[d] then _link_seen[d] = true; _link_dirs[#_link_dirs+1] = d end end
      if not _bwirp then
        local _implicit = {}
        local function _add_implicit(v)
          if v == nil then return end
          if S._is_rope(v) then v = S._rope_flat(v) end
          for _, part in ipairs(list_of(tostring(v or ""))) do
            local p = _norm_rpath_dir(part)
            p = tostring(p):gsub("/+$", "")
            if p == "" then p = "/" end
            _implicit[p] = true
          end
        end
        _add_implicit(_tv("CMAKE_C_IMPLICIT_LINK_DIRECTORIES"))
        _add_implicit(_tv("CMAKE_CXX_IMPLICIT_LINK_DIRECTORIES"))
        _add_implicit(_tv("CMAKE_PLATFORM_IMPLICIT_LINK_DIRECTORIES"))
        -- Collect linked shared library directories in CMake link order.
        -- Raw spellings (including //lib) are kept for filtering/output; only
        -- the implicit-directory comparison uses the collapsed spelling.
        local entries = {}
        local function _add_entry(e) e.idx = #entries + 1; entries[#entries+1] = e end
        for _, tok in ipairs(link_toks) do
          local s = tostring(tok)
          local pn = s:match("^%$%((.*)_OUT%)$")
          if pn then
            local lt2 = targets[resolve_target(pn)]
            if lt2 and not lt2.imported and (lt2.type == "SHARED" or lt2.type == "MODULE") then
              _add_entry({kind="target", name=lt2.name, dir=S._target_out_dir_abs(lt2), t=lt2})
            end
          elseif s:sub(1, 1) == "/" and (s:match("%.so$") or s:match("%.so%.") or s:find("%.so[%./]")) then
            local d = dirname(s)
            if d ~= "" then
              local nd = _norm_rpath_dir(d)
              if not _implicit[nd] then _add_entry({kind="path", dir=d}) end
            end
          end
        end
        local function _deps_of(lt)
          local deps, seen, stack = {}, {}, {}
          local function push_libs(x)
            if not x then return end
            if S._is_rope(x) then x = S._rope_flat(x) end
            for _, lib in ipairs(list_of(x)) do
              local sz = tostring(lib)
              local lo = sz:match("^%$<LINK_ONLY:(.*)>$")
              if lo then sz = lo end
              if not sz:find("$<", 1, true) then
                local nt = targets[resolve_target(sz)]
                if nt then stack[#stack+1] = nt end
              end
            end
          end
          local function push_target(nt)
            if not nt then return end
            push_libs(nt.link_libs)
            if nt.imported then
              push_libs(nt.props and nt.props.INTERFACE_LINK_LIBRARIES)
              if nt.link_libs_pub then push_libs(nt.link_libs_pub) end
            end
          end
          push_target(lt)
          while #stack > 0 do
            local nt = stack[#stack]; stack[#stack] = nil
            if nt ~= lt and not seen[nt.name] then
              seen[nt.name] = true
              deps[nt.name] = true
              push_target(nt)
            end
          end
          return deps
        end
        -- A target must precede any target it depends on (CMake link order).
        local n = #entries
        local out_edges, indeg = {}, {}
        for i = 1, n do out_edges[i] = {}; indeg[i] = 0 end
        for i = 1, n do
          local e = entries[i]
          if e.kind == "target" and e.t then
            local deps = _deps_of(e.t)
            for j = 1, n do
              local e2 = entries[j]
              if i ~= j and e2.kind == "target" and deps[e2.name] then
                out_edges[i][#out_edges[i]+1] = j
                indeg[j] = indeg[j] + 1
              end
            end
          end
        end
        local ready = {}
        for i = 1, n do if indeg[i] == 0 then ready[#ready+1] = i end end
        table.sort(ready)
        local ordered = {}
        while #ready > 0 do
          local i = table.remove(ready, 1)
          ordered[#ordered+1] = entries[i]
          for _, j in ipairs(out_edges[i]) do
            indeg[j] = indeg[j] - 1
            if indeg[j] == 0 then
              ready[#ready+1] = j
              table.sort(ready)
            end
          end
        end
        if #ordered < n then
          local used = {}
          for _, e in ipairs(ordered) do used[e.idx] = true end
          for i = 1, n do if not used[entries[i].idx] then ordered[#ordered+1] = entries[i] end end
        end
        for _, e in ipairs(ordered) do add_ldir(e.dir) end
      end
      local _irp_entries = {}
      local _irp_seen = {}
      local function add_irp(d)
        local ds = tostring(d)
        if ds ~= "" and not _irp_seen[ds] then _irp_seen[ds] = true; _irp_entries[#_irp_entries+1] = ds end
      end
      local function _rpath_values(v)
        local out = {}
        for _, part in ipairs(list_of(v or "")) do
          local _pt = tostring(part)
          if _pt:find("$<", 1, true) then
            for _, ev in ipairs(expand_tokens_for_target({_pt}, t.name)) do
              local _es = tostring(ev)
              if _es ~= "" then out[#out+1] = _es end
            end
          elseif _pt ~= "" then out[#out+1] = _pt end
        end
        return out
      end
      local _irp_raw = _tv("INSTALL_RPATH")
      if _irp_raw == nil or _irp_raw == "" then _irp_raw = _tv("CMAKE_INSTALL_RPATH") end
      if not truthy(_tv("CMAKE_SKIP_INSTALL_RPATH")) then
        for _, _p in ipairs(_rpath_values(_irp_raw)) do add_irp(_p) end
        local _use_lp = _tv("INSTALL_RPATH_USE_LINK_PATH")
        if _use_lp == nil or _use_lp == "" then _use_lp = _tv("CMAKE_INSTALL_RPATH_USE_LINK_PATH") end
        if truthy(_use_lp) then
          for _, d in ipairs(_link_dirs) do add_irp(d) end
        end
      end
      if _bwirp then
        for _, part in ipairs(_irp_entries) do add_r(part) end
      else
        for _, part in ipairs(_rpath_values(_tv("CMAKE_BUILD_RPATH") or "")) do add_r(tostring(part)) end
        for _, part in ipairs(_rpath_values(t.props.BUILD_RPATH or "")) do add_r(tostring(part)) end
        for _, d in ipairs(_link_dirs) do add_r(d) end
      end
      local _irp_str = table.concat(_irp_entries, ":")
      local _build_str = table.concat(dirs, ":")
      local _build_esc = _make_rpath_escape(_build_str)
      if _bwirp then
        if _build_str == "" then return "" end
        return " -Wl,-rpath," .. _build_esc
      end
      if t._installed and _irp_str ~= "" then
        if _build_str == "" then
          return " -Wl,-rpath," .. string.rep(":", #_irp_str)
        end
        local _pad = #_irp_str - #_build_str
        if _pad < 1 then _pad = 1 end
        return " -Wl,-rpath," .. _build_esc .. string.rep(":", _pad)
      end
      if _build_str == "" then return "" end
      return " -Wl,-rpath," .. _build_esc
    end
    local function build_rpath_link_flag()
      if truthy(R.get_var("CMAKE_SKIP_RPATH")) then return "" end
      local direct = {}
      local roots = {}
      for _, tok in ipairs(link_toks) do
        local pn = tostring(tok):match("^%$%((.*)_OUT%)$")
        if pn then
          local rn = resolve_target(pn)
          local rt = targets[rn]
          if rt and not rt.imported then
            direct[rn] = true
            if rt.type == "SHARED" then roots[#roots+1] = rt end
          end
        end
      end
      local dirs = {}
      local seen = {}
      local visited = {}
      local function add_dir(d)
        if not d or d == "" then return end
        d = _norm_rpath_dir(d)
        if d == "/lib" or d == "/usr/lib" or d == "/lib64" or d == "/usr/lib64" or d:match("^/opt/gcc") then return end
        if not seen[d] then seen[d] = true; dirs[#dirs+1] = d end
      end
      local function walk(tt, depth)
        if not tt or depth > 64 then return end
        if visited[tt.name] then return end
        visited[tt.name] = true
        for _, lib in ipairs(tt.link_libs or {}) do
          local s = tostring(lib)
          if s ~= "-Wl,--whole-archive" and s ~= "-Wl,--no-whole-archive" then
            local lo = s:match("^%$<LINK_ONLY:(.*)>$") or s
            local rn = resolve_target(lo)
            local lt = targets[rn]
            if lt and not lt.imported then
              if lt.type == "SHARED" and not direct[rn] and lt ~= t then
                add_dir(S._target_out_dir_abs(lt))
              end
              walk(lt, depth + 1)
            end
          end
        end
      end
      for _, rt in ipairs(roots) do walk(rt, 0) end
      if #dirs == 0 then return "" end
      return " -Wl,-rpath-link," .. _make_rpath_escape(table.concat(dirs, ":"))
    end
    if _ep_on then _ep_t2 = _now(); _ep_src = _ep_src + (_ep_t2 - _ep_t1) end
    -- CMP0060 (CMake < 3.3): full paths to libraries in implicit link
    -- directories are converted to -l flags; contiguous static archives
    -- are bracketed with -Wl,-Bstatic / -Wl,-Bdynamic.
    if t.type ~= "STATIC" and t.type ~= "OBJECT" and S._min_version then
      local _ma, _mi = tostring(S._min_version):match("^(%d+)%.(%d+)")
      local _mv = (tonumber(_ma) or 0) * 1000 + (tonumber(_mi) or 0)
      if _mv > 0 and _mv < 3003 then
        local _implicit = {["/lib"]=true, ["/usr/lib"]=true, ["/lib64"]=true, ["/usr/lib64"]=true, ["/usr/local/lib"]=true}
        local _new = {}
        local _in_static = false
        local function _close_static() if _in_static then _new[#_new+1] = "-Wl,-Bdynamic"; _in_static = false end end
        for _, _tok in ipairs(link_toks) do
          local _s = tostring(_tok)
          local _d = _s:match("^(.*)/[^/]+$") or ""
          local _bn = _s:match("([^/]+)$") or ""
          local _ln = nil
          local _is_static = false
          if _s:sub(1, 1) == "/" and _implicit[_d] then
            _ln = _bn:match("^lib(.+)%.so.*$") or _bn:match("^lib(.+)%.a$")
            if _bn:match("%.a$") then _is_static = true end
          end
          if _ln and _ln ~= "" then
            if _is_static then
              if not _in_static then _new[#_new+1] = "-Wl,-Bstatic"; _in_static = true end
              _new[#_new+1] = "-l" .. _ln
            else
              _close_static()
              _new[#_new+1] = "-l" .. _ln
            end
          else
            _close_static()
            _new[#_new+1] = _s
          end
        end
        _close_static()
        link_toks = _new
      end
    end
    -- link/archive rule
    local out_rel = target_out_rel(t)
    local odir = dirname(out_rel)
    -- Sources that are custom-command outputs are target-level pre-build
    -- dependencies in CMake even when they do not compile into objects
    -- (generated .pc files, data files). Gate archive/link on them too.
    local _gen_src_deps, _gen_src_seen = {}, {}
    for _, _gs in ipairs(t.sources or {}) do
      local _gsp = src_abs(t, _gs)
      local _grel = rel_or_abs(builddir, _gsp)
      local _gk = nil
      if generated[_grel] then _gk = _grel
      elseif generated[_gsp] then _gk = _gsp end
      if _gk and not _gen_src_seen[_gk] then
        _gen_src_seen[_gk] = true
        _gen_src_deps[#_gen_src_deps+1] = _gk
      end
    end
    local _gen_src_dep_str = #_gen_src_deps > 0 and (" " .. table.concat(_gen_src_deps, " ")) or ""
    if t.type == "STATIC" then
      mw(out_rel .. ": $(" .. t.name .. "_OBJS)" .. _gen_src_dep_str .. " " .. deps_on_str(t) .. "\n")
      mw("\t$(ECHO) [AR] " .. out_rel .. "\n")
      mw("\t$(Q)mkdir -p " .. (odir == "." and "." or odir) .. "\n")
      mw("\t$(Q)rm -f " .. out_rel .. "\n")
      mw("\t$(Q)" .. ar_tool .. " rcs " .. out_rel .. " $(" .. t.name .. "_OBJS)\n")
      mw("\t$(Q)" .. ranlib_tool .. " " .. out_rel .. "\n")
    elseif t.type == "SHARED" or t.type == "MODULE" then
      local comp = host and (is_cxx_t and "$(HOSTCXX)" or "$(HOSTCC)") or (is_cxx_t and "$(CXX)" or "$(CC)")
      local _ldep = ""
      if truthy(R.get_var("CMAKE_" .. (is_cxx_t and "CXX" or "C") .. "_LINK_DEPENDS_USE_LINKER")) and not truthy(t.props.LINK_DEPENDS_NO_SHARED) and not truthy(t._init_vars and t._init_vars.CMAKE_LINK_DEPENDS_NO_SHARED) and not truthy(R.get_var("CMAKE_LINK_DEPENDS_NO_SHARED")) then
        _ldep = " -Wl,--dependency-file=" .. S._target_depfile_rel(t)
      end
      local soname_flag = ""
      if t.type == "SHARED" then
        soname_flag = " -Wl,-soname,$(" .. t.name .. "_SONAME)"
      end
      mw(out_rel .. ": $(" .. t.name .. "_OBJS) " .. table.concat(link_file_deps, " ") .. _gen_src_dep_str .. " " .. deps_on_str(t) .. "\n")
      mw("\t$(ECHO) [LD] " .. out_rel .. "\n")
      mw("\t$(Q)mkdir -p " .. (odir == "." and "." or odir)
        .. (_ldep ~= "" and (" " .. (dirname(S._target_depfile_rel(t)) == "." and "." or dirname(S._target_depfile_rel(t)))) or "") .. "\n")
      mw("\t$(Q)" .. comp .. " -shared" .. soname_flag .. _ldep .. _link_shared_flag .. _link_cxxflags .. _link_cfg_flags .. build_rpath_flag() .. " " .. _link_ldflags .. " " .. table.concat(linkopts, " ") .. " " .. table.concat(linkdirs, " ") .. " -o " .. out_rel .. " $(" .. t.name .. "_OBJS) " .. table.concat(link_toks, " ") .. build_rpath_link_flag() .. "\n")
      -- build-time symlinks (Q5 yes): libX.so -> libX.so.<version>, libX.so.<soversion> -> libX.so.<version>
      if t.type == "SHARED" and (t.props.VERSION or t.props.SOVERSION) then
        local base = (t.props.PREFIX ~= nil and t.props.PREFIX or "lib") .. out_name_of(t)
        local ver_file = out_rel
        local _plain_target = basename(ver_file)
        if t.props.SOVERSION and tostring(t.props.SOVERSION) ~= "" then
          local _sover_name = base .. ".so." .. tostring(t.props.SOVERSION)
          _plain_target = _sover_name
          if (not t.props.VERSION) or tostring(t.props.SOVERSION) ~= tostring(t.props.VERSION) then
            local sover_rel = (odir == "." and "" or odir .. "/") .. _sover_name
            mw("\t$(Q)ln -sf " .. basename(ver_file) .. " " .. sover_rel .. "\n")
          end
        end
        local plain_rel = (odir == "." and "" or odir .. "/") .. base .. ".so"
        if plain_rel ~= ver_file then mw("\t$(Q)ln -sf " .. _plain_target .. " " .. plain_rel .. "\n") end
      end
    elseif t.type == "EXECUTABLE" then
      local comp = host and (is_cxx_t and "$(HOSTCXX)" or "$(HOSTCC)") or (is_cxx_t and "$(CXX)" or "$(CC)")
      local _ldep = ""
      if truthy(R.get_var("CMAKE_" .. (is_cxx_t and "CXX" or "C") .. "_LINK_DEPENDS_USE_LINKER")) and not truthy(t.props.LINK_DEPENDS_NO_SHARED) and not truthy(t._init_vars and t._init_vars.CMAKE_LINK_DEPENDS_NO_SHARED) and not truthy(R.get_var("CMAKE_LINK_DEPENDS_NO_SHARED")) then
        _ldep = " -Wl,--dependency-file=" .. S._target_depfile_rel(t)
      end
      local _expflags = ""
      if truthy(t.props.ENABLE_EXPORTS) then _expflags = " -Wl,--export-dynamic -rdynamic" end
      mw(out_rel .. ": $(" .. t.name .. "_OBJS) " .. table.concat(link_file_deps, " ") .. _gen_src_dep_str .. " " .. deps_on_str(t) .. "\n")
      mw("\t$(ECHO) [LD] " .. out_rel .. "\n")
      mw("\t$(Q)mkdir -p " .. (odir == "." and "." or odir)
        .. (_ldep ~= "" and (" " .. (dirname(S._target_depfile_rel(t)) == "." and "." or dirname(S._target_depfile_rel(t)))) or "") .. "\n")
      mw("\t$(Q)" .. comp .. _expflags .. _ldep .. _link_cxxflags .. _link_cfg_flags .. " " .. _link_ldflags .. " " .. build_rpath_flag() .. " " .. table.concat(linkopts, " ") .. " " .. table.concat(linkdirs, " ") .. " -o " .. out_rel .. " $(" .. t.name .. "_OBJS) " .. table.concat(link_toks, " ") .. build_rpath_link_flag() .. "\n")
    end
    if _ep_on then _ep_link = _ep_link + (_now() - _ep_t2) end
    mw("\n")
  end
  -- directories as order-only targets: emit pattern-less explicit dirs
  local dirset = {}
  for _, t in ipairs(real_targets) do
    for _, s in ipairs(t._objs or {}) do dirset[dirname(s)] = true end
    dirset[dirname(target_out_rel(t))] = true
    -- The link depfile lives in CMakeFiles/<target>.dir/, which may
    -- differ from the object dir when sources are partitioned. It must
    -- exist before ld opens it (ld.bfd fails with EINVAL otherwise).
    dirset[dirname(S._target_depfile_rel(t))] = true
  end
  for g in pairs(generated) do dirset[dirname(g)] = true end
  mw("# order-only directories\n")
  local dlist = {}
  for d in pairs(dirset) do dlist[#dlist+1] = d end
  table.sort(dlist)
  for _, d in ipairs(dlist) do
    if d ~= "." and d ~= "" then mw(d .. ":\n\t$(Q)mkdir -p " .. d .. "\n\n") end
  end
  -- test target (Q7 yes: simple)
  mw("test:\n")
  local anytest = false
  for _, tst in ipairs(R.tests or {}) do
    anytest = true
    local cmd = {}
    for _, a in ipairs(tst.command or {}) do cmd[#cmd+1] = shell_quote(expand_all(tostring(a), nil)) end
    mw("\t$(Q)" .. table.concat(cmd, " ") .. "\n")
  end
  if not anytest then mw("\t$(Q)echo \"no tests defined\"\n") end
  mw("\ncheck: test\n\n")
  mw("preinstall: all\npreinstall/fast: preinstall\n\n")
  -- clean
  mw("clean:\n")
  for _, t in ipairs(real_targets) do
    mw("\t$(Q)rm -f $(" .. t.name .. "_OBJS) $(" .. t.name .. "_OUT)\n")
  end
  mw("\t$(Q)rm -f $(GEN_CLEAN)\n\n")
  -- install
  -- Oracle only generates an install target when the project defined
  -- install() rules. With none (e.g. CMAKE_INSTALL_PREFIX empty gates
  -- them off, luv), `make install` must fail "No rule to make target"
  -- instead of silently doing nothing. cfake --install (CFAKE_INSTALL_ONLY)
  -- keeps the target so the driver still reaches the rules when present;
  -- with zero installs there is nothing to run and oracle fails too.
  if #(R.installs or {}) > 0 then
    mw("ifeq ($(CFAKE_INSTALL_ONLY),1)\ninstall:\nelse\ninstall: all\nendif\n")
  end
  local _inst_comp = nil
  local function iw(s)
    if _inst_comp ~= nil and type(s) == "string" and s:sub(1,1) == "\t" and s:sub(-1) == "\n" then
      local body = s:sub(2, -2)
      body = body:gsub("^%$%(Q%)", "")
      mw("\t$(Q)if [ -z \"$(CFAKE_COMPONENT)\" ] || [ \"$(CFAKE_COMPONENT)\" = \"" .. _inst_comp .. "\" ]; then " .. body .. "; fi\n")
    else
      mw(s)
    end
  end
  local function dest_for(dest)
    dest = tostring(dest or "")
    dest = expand_all(dest, nil)
    if dest:sub(1,1) == "/" then return "$(DESTDIR)" .. dest end
    -- Keep the install prefix as a Make variable so cmake --install
    -- --prefix overrides work for every configured prefix, including /.
    return "$(DESTDIR)$(prefix)/" .. dest
  end
  local function perms_str(rec, default)
    if rec.permissions and #rec.permissions > 0 then
      local m = ""
      for _, p in ipairs(rec.permissions) do
        if p == "OWNER_READ" then m = m .. "4" end
      end
      -- full mapping
      local map = {OWNER_READ="0400", OWNER_WRITE="0200", OWNER_EXECUTE="0100",
        GROUP_READ="0040", GROUP_WRITE="0020", GROUP_EXECUTE="0010",
        WORLD_READ="0004", WORLD_WRITE="0002", WORLD_EXECUTE="0001",
        SETUID="4000", SETGID="2000"}
      local acc = 0
      for _, p in ipairs(rec.permissions) do if map[p] then acc = acc + tonumber(map[p], 8) end end
      if acc > 0 then return string.format("%o", acc) end
    end
    return default
  end
  -- Race-safe file install for Makefile emit: busybox install -D
  -- fails with File exists when OBS POST_BUILD component installs
  -- run in parallel and create the same directories. The guard
  -- serializes the common case (file absent) and treats an
  -- already-present identical destination as success.
  local function _install_cmd(mode, src, dst)
    return "install -D -m " .. mode .. " " .. src .. " " .. dst .. " 2>/dev/null || test -f " .. dst
  end
  -- install(CODE ...) and install(SCRIPT ...) records share one variable
  -- scope in cmake's cmake_install.cmake. Keep the code text of the
  -- preceding CODE records so a SCRIPT can run with the same values.
  local _inst_code_ctx = {}
  local _inst_script_n = 0
  for _, rec in ipairs(R.installs or {}) do
    _inst_comp = rec.component
    if rec.kind == "TARGETS" then
      local dest = rec.destination or gv("CMAKE_INSTALL_LIBDIR") or "lib"
      -- INTERFACE targets have no artifact: install() copies only the
      -- INCLUDES DESTINATION headers (upstream behaviour).
      local _iface_only = true
      for _, tn0 in ipairs(rec.targets or {}) do local t0 = targets[resolve_target(tn0)]; if not t0 or t0.type ~= "INTERFACE" then _iface_only = false end end
      if _iface_only then
        if rec.INCLUDES_DEST then
          for _, tn0 in ipairs(rec.targets or {}) do
            local t0 = targets[resolve_target(tn0)]
            if t0 then
              for _, h in ipairs(t0.sources or {}) do
                if classify_source(h) == "HEADER" then
                  local hp = h:sub(1,1) == "/" and h or (t0.dir_src .. "/" .. h)
                  if file_exists(hp) then iw("\t$(Q)install -D -m 644 " .. hp .. " " .. dest_for(rec.INCLUDES_DEST) .. "/" .. basename(hp) .. "\n") end
                end
              end
              for _, d0 in ipairs(t0.includes_pub or {}) do
                local dd0 = tostring(d0)
                if dd0:sub(1,1) == "/" and is_dir(dd0) then
                  iw("\t$(Q)mkdir -p " .. dest_for(rec.INCLUDES_DEST) .. "\n")
                  iw("\t$(Q)cp -a " .. dd0 .. "/. " .. dest_for(rec.INCLUDES_DEST) .. "/\n")
                end
              end
            end
          end
        end
        goto continue_targets
      end
      local _bindir = gv("CMAKE_INSTALL_BINDIR") or "bin"
      local _libdir = gv("CMAKE_INSTALL_LIBDIR") or "lib"
      local function _dflt(v, dflt) if v == nil or v == "" then return dflt end return v end
      local adest, ldest, rdest = _dflt(rec.ARCHIVE, _libdir), _dflt(rec.LIBRARY, _libdir), _dflt(rec.RUNTIME, _bindir)
      if rec.destination ~= nil and rec.destination ~= "" then
        if rec.ARCHIVE == nil or rec.ARCHIVE == "" then adest = rec.destination end
        if rec.LIBRARY == nil or rec.LIBRARY == "" then ldest = rec.destination end
        if rec.RUNTIME == nil or rec.RUNTIME == "" then rdest = rec.destination end
      end
      local function _tcomp(v) if v ~= nil then return v end return rec.component end
      for _, tn in ipairs(rec.targets or {}) do
        local t = targets[resolve_target(tn)]
        if t then
          local mode = "644"
          if rec.permissions then mode = perms_str(rec, mode) end
          _inst_comp = rec.component
          if t.type == "OBJECT" then
            _inst_comp = _tcomp(rec.OBJECTS_COMPONENT)
            local odest = (rec.OBJECTS ~= nil and rec.OBJECTS ~= "" and rec.OBJECTS) or rec.destination or adest
            local _cfg = gv("CMAKE_BUILD_TYPE") or ""
            local _objsub = (_cfg ~= "" and ("objects-" .. _cfg) or "objects") .. "/" .. t.name
            local _marker = "CMakeFiles/" .. t.name .. ".dir/"
            for _, _ob in ipairs(t._objs or {}) do
              local _obs = tostring(_ob)
              local _pos = _obs:find(_marker, 1, true)
              local _relobj = _pos and _obs:sub(_pos + #_marker) or basename(_obs)
              local _dst = dest_for(odest) .. "/" .. _objsub .. "/" .. _relobj
              iw("\t$(Q)install -D -m " .. mode .. " " .. shell_quote(_obs) .. " " .. shell_quote(_dst) .. "\n")
            end
          else
          local fname = target_filename(t)
          local is_lib = (t.type ~= "EXECUTABLE")
          local d = is_lib and (t.type == "STATIC" and adest or ldest) or rdest
          if t.type == "EXECUTABLE" then mode = "755" end
          local srcf = target_out_rel(t)
          local _artifact_comp = rec.component
          if t.type == "EXECUTABLE" then _artifact_comp = _tcomp(rec.RUNTIME_COMPONENT)
          elseif t.type == "STATIC" then _artifact_comp = _tcomp(rec.ARCHIVE_COMPONENT)
          else _artifact_comp = _tcomp(rec.LIBRARY_COMPONENT) end
          local _namelink_comp = _artifact_comp
          if rec.NAMELINK_COMPONENT ~= nil then _namelink_comp = rec.NAMELINK_COMPONENT end
          _inst_comp = _artifact_comp
          iw("\t$(Q)install -D -m " .. mode .. " " .. srcf .. " " .. dest_for(d) .. "/" .. fname .. "\n")
          if t.type == "SHARED" and (t.props.VERSION or t.props.SOVERSION) then
            local base = (t.props.PREFIX ~= nil and t.props.PREFIX or "lib") .. out_name_of(t)
            if t.props.VERSION then
              local _namelink_tgt = fname
              if t.props.SOVERSION and t.props.SOVERSION ~= t.props.VERSION then
                _namelink_tgt = base .. ".so." .. t.props.SOVERSION
              end
              _inst_comp = _namelink_comp
              iw("\t$(Q)mkdir -p -- " .. dest_for(d) .. " && ln -sf " .. _namelink_tgt .. " " .. dest_for(d) .. "/" .. base .. ".so\n")
              if t.props.SOVERSION and t.props.SOVERSION ~= t.props.VERSION then
                _inst_comp = _artifact_comp
                iw("\t$(Q)mkdir -p -- " .. dest_for(d) .. " && ln -sf " .. fname .. " " .. dest_for(d) .. "/" .. base .. ".so." .. t.props.SOVERSION .. "\n")
              end
            end
          end
          end
          if rec.PUBLIC_HEADER ~= nil then
            _inst_comp = _tcomp(rec.PUBLIC_HEADER_COMPONENT)
            local _phdest = rec.PUBLIC_HEADER
            if _phdest == "" then _phdest = gv("CMAKE_INSTALL_INCLUDEDIR") or "include" end
            local _phlist = t.props.PUBLIC_HEADER or ""
            for _, _h in ipairs(list_of(_phlist)) do
              local _hp = tostring(_h)
              local _src = _hp
              if _hp:sub(1,1) ~= "/" then
                local _cands2 = {(rec.dir and rec.dir.src) or "", (t.dir_src or ""), dirname(t.dir_src or ""), (t.dir_bin or builddir), CFAKE_SRCDIR}
                for _, _base in ipairs(_cands2) do
                  if _base ~= "" and file_exists(_base .. "/" .. _hp) then _src = _base .. "/" .. _hp; break end
                end
              end
              iw("\t$(Q)install -D -m 644 " .. shell_quote(_src) .. " " .. dest_for(_phdest) .. "/" .. basename(_hp) .. "\n")
            end
          end
        end
      end
      ::continue_targets::
    elseif rec.kind == "FILES" then
      local dest = rec.destination or ""
      local mode = rec.programs and "755" or "644"
      if rec.permissions then mode = perms_str(rec, mode) end
      local _flatfiles = {}
      for _, f in ipairs(rec.files or {}) do for _, part in ipairs(list_of(tostring(f))) do _flatfiles[#_flatfiles+1] = part end end
      for _, f in ipairs(_flatfiles) do
        local ff = expand_all(tostring(f), nil)
        if ff ~= "" then
        local srcf = ff
        if ff:sub(1,1) ~= "/" then
          local cand = (rec.dir.src or srcdir) .. "/" .. ff
          local candb = (rec.dir.bin or builddir) .. "/" .. ff
          if file_exists(cand) then srcf = cand elseif file_exists(candb) then srcf = candb else srcf = cand end
        end
        local dname = rec.rename or basename(ff)
        -- A build-tree symlink installed via FILES keeps its link target
        -- under cmake. Emit a shell test so the generated Makefile
        -- recreates the link at install time (target exists or not at
        -- configure time, the link is created by POST_BUILD).
        local _dst = dest_for(dest) .. "/" .. dname
        local _inst = _install_cmd(mode, shell_quote(srcf), shell_quote(_dst))
        local _link =
          "if [ -L " .. shell_quote(srcf) .. " ]; then mkdir -p -- " .. shell_quote(dest_for(dest)) .. " && rm -f -- " .. shell_quote(_dst) .. " && _cfake_tgt=$$(readlink -- " .. shell_quote(srcf) .. ") && ln -s -- \"$$_cfake_tgt\" " .. shell_quote(_dst) .. "; else " .. _inst .. "; fi"
        if rec.optional then
          iw("\t$(Q)if [ -f " .. shell_quote(srcf) .. " ]; then " .. _link .. "; fi\n")
        else
          iw("\t$(Q)" .. _link .. "\n")
        end
        end
      end
    elseif rec.kind == "DIRECTORY" then
      local dest = rec.destination or ""
      for _, d in ipairs(rec.directories or {}) do
        local dd = expand_all(tostring(d), nil)
        -- Oracle tolerates a leading ':' before the directory path
        -- (mbedtls p256-m passes DIRECTORY :<srcdir>). Strip it.
        dd = dd:gsub("^:", "")
        local srcd = dd
        if dd:sub(1,1) ~= "/" then
          local _cs = (rec.dir.src or srcdir) .. "/" .. dd
          local _cb = (rec.dir.bin or builddir) .. "/" .. dd
          if file_exists(_cs) then srcd = _cs elseif file_exists(_cb) then srcd = _cb else srcd = _cs end
        end
        -- An absolute directory is installed from where it is named. A
        -- build-tree dir may not exist yet at configure time: the
        -- tablegen'd headers land there during the build, so falling
        -- back to the source tree would install an incomplete copy.
        local trailing = dd:sub(-1) == "/"
        local base = basename(dd:gsub("/+$", ""))
        local targetdir = trailing and dest_for(dest) or (dest_for(dest) .. "/" .. base)
        local _pats = rec.patterns or {}
        if #_pats == 0 and not rec.files_matching then
          iw("\t$(Q)mkdir -p " .. targetdir .. "\n")
          iw("\t$(Q)cp -a " .. shell_quote(srcd) .. "/. " .. targetdir .. "/\n")
        else
          local _exc_p, _exc_r, _inc_p, _inc_r = {}, {}, {}, {}
          for _, _p in ipairs(_pats) do
            local _pp, _pk, _pe
            if type(_p) == "table" then _pp = _p.pat; _pk = _p.kind or "PATTERN"; _pe = _p.exclude
            else _pp = _p; _pk = "PATTERN"; _pe = false end
            _pp = tostring(_pp or "")
            if _pp ~= "" then
              if _pk == "REGEX" then
                if _pe then _exc_r[#_exc_r+1] = _pp else _inc_r[#_inc_r+1] = _pp end
              else
                local _cv = _pp:gsub("([^%w_%.%-%*%?%[%]/])", "\\%1"):gsub("%$", "$$$$")
                if _pe then _exc_p[#_exc_p+1] = _cv else _inc_p[#_inc_p+1] = _cv end
              end
            end
          end
          local function _dq(x)
            x = tostring(x):gsub("\\", "\\\\"):gsub("\"", "\\\"")
            return "\"" .. x .. "\""
          end
          local _src_dq = _dq(srcd)
          local _dst_dq = _dq(targetdir)
          local _sh = { "mkdir -p " .. _dst_dq .. " && ",
            "(cd " .. shell_quote(srcd) .. " && find . \\( -type d -o -type f -o -type l \\) -print) | while IFS= read -r _cf_f; do ",
            "[ \"$$_cf_f\" = \".\" ] && continue; ",
            "_cf_r=$${_cf_f#./}; _cf_n=$${_cf_r##*/}; " }
          if #_exc_p > 0 or #_exc_r > 0 then
            _sh[#_sh+1] = "_cf_skip=; "
            if #_exc_p > 0 then
              local _cases = {}
              for _, _p in ipairs(_exc_p) do _cases[#_cases+1] = "*/" .. _p .. "/*" end
              _sh[#_sh+1] = "case \"/$$_cf_r/\" in " .. table.concat(_cases, "|") .. ") _cf_skip=1;; esac; "
            end
            for _, _r in ipairs(_exc_r) do
              _sh[#_sh+1] = "printf %s \"/$$_cf_r/\" | grep -Eq -- " .. shell_quote(_r):gsub("%$", "$$$$") .. " && _cf_skip=1; "
            end
            _sh[#_sh+1] = "[ -n \"$$_cf_skip\" ] && continue; "
          end
          _sh[#_sh+1] = "if [ ! -L " .. _src_dq .. "/\"$$_cf_r\" ] && [ -d " .. _src_dq .. "/\"$$_cf_r\" ]; then mkdir -p " .. _dst_dq .. "/\"$$_cf_r\" && continue; fi; "
          if rec.files_matching and (#_inc_p > 0 or #_inc_r > 0) then
            _sh[#_sh+1] = "_cf_ok=; "
            if #_inc_p > 0 then
              _sh[#_sh+1] = "case \"$$_cf_n\" in " .. table.concat(_inc_p, "|") .. ") _cf_ok=1;; esac; "
            end
            for _, _r in ipairs(_inc_r) do
              _sh[#_sh+1] = "[ -n \"$$_cf_ok\" ] || { printf %s \"$$_cf_n\" | grep -Eq -- " .. shell_quote(_r):gsub("%$", "$$$$") .. " && _cf_ok=1; }; "
            end
            _sh[#_sh+1] = "[ -n \"$$_cf_ok\" ] || continue; "
          end
          _sh[#_sh+1] = "mkdir -p " .. _dst_dq .. "/\"$$(dirname \"$$_cf_r\")\" && cp -a " .. _src_dq .. "/\"$$_cf_r\" " .. _dst_dq .. "/\"$$_cf_r\" || exit 1; done"
          iw("\t$(Q)" .. table.concat(_sh) .. "\n")
        end
      end
    elseif rec.kind == "CODE" then
      local code = expand_genex_in_string(tostring(rec.code or ""), nil)
      if code:find("set%s*%(", 1) then _inst_code_ctx[#_inst_code_ctx+1] = code end
      -- common pattern: copy_if_not_exists("src" "dst")
      local s, dst = code:match('copy_if_not_exists%s*%(%s*"([^"]+)"%s*"([^"]+)"%s*%)')
      if s then
        iw("\t$(Q)test -e " .. shell_quote(dst) .. " || install -D -m 644 " .. shell_quote(s) .. " " .. shell_quote(dst) .. "\n")
      else
        -- Translate the install-time script subset to shell. Raw cmake
        -- text is not shell: file(WRITE ...) reached the recipe verbatim
        -- and failed, or vanished under a component guard as an empty
        -- command. Handle set/file(WRITE/APPEND/REMOVE)/configure_file
        -- with literal-quoted arguments. Unknown statements emit true
        -- so component guards stay syntactically valid.
        local _lines = {}
        local _vars = {}
        local function _dq(_x)
          _x = tostring(_x or "")
          _x = _x:gsub("\n", "\\n"):gsub("\t", "\\t")
          return '"' .. _x:gsub('"', '\\"'):gsub("`", "\\`") .. '"'
        end
        local function _unq(_x)
          _x = tostring(_x or ""):match("^%s*(.-)%s*$") or ""
          do
            local _br = _x:match("^%[(=*)%[(.*)%]%=*%]$")
            if _br and _br == (_x:match("^%[(=*)%[") or "") then
              local _eq = _x:match("^%[(=*)%[")
              local _inner = _x:sub(#_eq + 3, #_x - #_eq - 2)
              _x = _inner
            end
          end
          if _x:sub(1,1) == '"' and _x:sub(-1) == '"' and #_x >= 2 then
            _x = _x:sub(2,-2):gsub('\\"', '"'):gsub("\\n", "\n"):gsub("\\t", "\t")
          end
          _x = _x:gsub("%$ENV{DESTDIR}", "$(DESTDIR)")
          _x = _x:gsub("%$%{([^}]+)%}", function(_n)
            if _vars[_n] ~= nil then return tostring(_vars[_n]) end
            local _v = get_var(_n)
            return _v ~= nil and tostring(_v) or ""
          end)
          return _x
        end
        local function _splitargs(_s)
          local _out = {}; local _cur = ""; local _inq = false
          local _skip = false
          for _i = 1, #_s do
            local _c = _s:sub(_i,_i)
            local _n = _s:sub(_i+1,_i+1)
            if _skip then _skip = false
            elseif _c == "\\" and _inq then _cur = _cur .. _c; _skip = false
            elseif _c == '"' then _inq = not _inq; _cur = _cur .. _c
            elseif (_c == " " or _c == "\t" or _c == "\n") and not _inq then
              if _cur ~= "" then _out[#_out+1] = _cur; _cur = "" end
            else _cur = _cur .. _c end
          end
          if _cur ~= "" then _out[#_out+1] = _cur end
          return _out
        end
        local _rest = code
        while true do
          local _first = _rest:find("%S")
          if not _first then break end
          _rest = _rest:sub(_first)
          if _rest:sub(1, 1) == "#" then
            local _nl = _rest:find("\n")
            if not _nl then break end
            _rest = _rest:sub(_nl + 1)
          else
            local _cname, _pstart = _rest:match("^([%a_][%w_]*)%s*()%(")
            if not _cname then
              local _nl = _rest:find("[\n;]")
              if not _nl then break end
              _rest = _rest:sub(_nl + 1)
            else
              local _i = _pstart + 1
              local _depth = 1
              local _inq = false
              while _i <= #_rest and _depth > 0 do
                local _ch = _rest:sub(_i, _i)
                if _inq then
                  if _ch == "\\" then _i = _i + 1
                  elseif _ch == '"' then _inq = false end
                else
                  if _ch == '"' then _inq = true
                  elseif _ch == "(" then _depth = _depth + 1
                  elseif _ch == ")" then _depth = _depth - 1 end
                end
                if _depth > 0 then _i = _i + 1 end
              end
              if _depth ~= 0 then break end
              local _body = _rest:sub(_pstart + 1, _i - 1)
              _rest = _rest:sub(_i + 1)
              local _cu = _cname:upper()
              local _args = _splitargs(_body)
              if _cu == "SET" then
                _vars[tostring(_args[1] or ""):match("^%s*(.-)%s*$")] = _unq(_args[2] or "")
              elseif _cu == "STRING" then
                local _op = tostring(_args[1] or ""):match("^%s*(.-)%s*$"):upper()
                if _op == "PREPEND" or _op == "APPEND" then
                  local _vn = tostring(_args[2] or ""):match("^%s*(.-)%s*$")
                  local _val = _unq(_args[3] or "")
                  local _cur = _vars[_vn]
                  if _cur == nil then local _gv = get_var(_vn); _cur = _gv ~= nil and tostring(_gv) or "" end
                  if _op == "PREPEND" then _vars[_vn] = _val .. _cur else _vars[_vn] = _cur .. _val end
                end
              elseif _cu == "FILE" then
                local _sub = tostring(_args[1] or ""):match("^%s*([%a_][%w_]*)") or ""
                _sub = _sub:upper()
                if _sub == "WRITE" or _sub == "APPEND" then
                  local _path = _unq(_args[2] or "")
                  local _parts = {}
                  for _ai = 3, #_args do _parts[#_parts+1] = _unq(_args[_ai]) end
                  local _content = table.concat(_parts, "")
                  local _op = (_sub == "APPEND") and ">>" or ">"
                  _lines[#_lines+1] = "printf %s " .. _dq(_content) .. " " .. _op .. " " .. shell_quote(_path)
                elseif _sub == "REMOVE" then
                  for _ai = 2, #_args do _lines[#_lines+1] = "rm -f -- " .. shell_quote(_unq(_args[_ai])) end
                elseif _sub == "MAKE_DIRECTORY" then
                  for _ai = 2, #_args do _lines[#_lines+1] = "mkdir -p -- " .. shell_quote(_unq(_args[_ai])) end
                elseif _sub == "CREATE_LINK" then
                  local _src = _unq(_args[2] or "")
                  local _dst = _unq(_args[3] or "")
                  local _sym = false
                  for _ai = 4, #_args do
                    if tostring(_args[_ai]):upper():find("SYMBOLIC", 1, true) then _sym = true end
                  end
                  local _dm = _dst:match("^(.*)/[^/]*$") or "."
                  local _sq = shell_quote(_src); local _dq2 = shell_quote(_dst); local _dmq = shell_quote(_dm)
                  if _sym then
                    _lines[#_lines+1] = "mkdir -p -- " .. _dmq .. " && ln -sfn -- " .. _sq .. " " .. _dq2
                  else
                    _lines[#_lines+1] = "mkdir -p -- " .. _dmq .. " && (ln -f -- " .. _sq .. " " .. _dq2 .. " 2>/dev/null || cp -f -- " .. _sq .. " " .. _dq2 .. ")"
                  end
                elseif _sub == "CHMOD" then
                  local _mode = _unq(_args[2] or "")
                  for _ai = 3, #_args do _lines[#_lines+1] = "chmod " .. shell_quote(_mode) .. " -- " .. shell_quote(_unq(_args[_ai])) end
                else
                  _lines[#_lines+1] = "true"
                end
              elseif _cu == "CONFIGURE_FILE" then
                local _src = _unq(_args[1] or ""); local _dst = _unq(_args[2] or "")
                _lines[#_lines+1] = "cp -- " .. shell_quote(_src) .. " " .. shell_quote(_dst)
              elseif _cu == "EXECUTE_PROCESS" then
        -- install(CODE) scripts (glslang) run tool commands with
        -- execute_process(COMMAND ... -E create_symlink ... WORKING_DIRECTORY ...).
        -- Translate the -E subcommands to shell; skip the rest.
        local _tk = _splitargs(_body)
        local _wd = nil
        local _cmd = {}
        local _i2 = 1
        while _i2 <= #_tk do
          local _t = _unq(_tk[_i2])
          if _t == "COMMAND" then
            _i2 = _i2 + 1
            while _i2 <= #_tk do
              local _n2 = tostring(_tk[_i2]):match("^%s*(%u[%u_]*)%s*$")
              if _n2 then break end
              _cmd[#_cmd+1] = _unq(_tk[_i2]); _i2 = _i2 + 1
            end
          elseif _t == "WORKING_DIRECTORY" then
            _wd = _unq(_tk[_i2+1] or ""); _i2 = _i2 + 2
          else _i2 = _i2 + 1 end
        end
        if #_cmd >= 3 and _cmd[2] == "-E" then
          local _sub2 = tostring(_cmd[3]):lower()
          local _pre = (_wd and _wd ~= "") and ("cd -- " .. shell_quote(_wd) .. " && ") or ""
          if _sub2 == "create_symlink" and _cmd[4] and _cmd[5] then
            _lines[#_lines+1] = _pre .. "rm -f -- " .. shell_quote(_cmd[5]) .. " && ln -sfn -- " .. shell_quote(_cmd[4]) .. " " .. shell_quote(_cmd[5])
          elseif (_sub2 == "copy" or _sub2 == "copy_if_different") and _cmd[4] and _cmd[5] then
            _lines[#_lines+1] = _pre .. "cp -f -- " .. shell_quote(_cmd[4]) .. " " .. shell_quote(_cmd[5])
          end
        end
      elseif _cu == "IF" or _cu == "ELSE" or _cu == "ENDIF" or _cu == "MESSAGE" then
                -- control flow / diagnostics: keep processing statements; unconditional
                -- DESTDIR prepend is equivalent for the common Qt link script pattern.
              else
                _lines[#_lines+1] = "true"
              end
            end
          end
        end
        if #_lines == 0 then _lines = {"true"} end
        iw("\t$(Q)" .. table.concat(_lines, " && ") .. "\n")
      end
    elseif rec.kind == "SCRIPT" then
      -- cmake runs the script with cmake -P in the install context.
      -- Emit a wrapper that replays the earlier install(CODE) set()
      -- statements and then includes the script, so install-time
      -- variables (zig_EXE, ZIG_INSTALL_ARGS) reach it.
      _inst_script_n = _inst_script_n + 1
      local _wrap = builddir .. "/CMakeFiles/cfake-install-" .. _inst_script_n .. ".cmake"
      local _wf = io.open(_wrap, "w")
      if _wf then
        for _, _ct in ipairs(_inst_code_ctx) do _wf:write(_ct, "\n") end
        _wf:write("include(\"" .. tostring(rec.script) .. "\")\n")
        _wf:close()
      end
      local _rel = rel_or_abs(builddir, _wrap)
      iw("\t$(Q)$(CFAKE_EXECUTABLE) -P " .. _rel .. "\n")
    elseif rec.kind == "EXPORT_INSTALL" then
      local dest = rec.destination or "lib/cmake"
      local fname = rec.file or (rec.export .. ".cmake")
      -- COMPONENT on install(EXPORT) limits this file to that
      -- component. Without one, every component install copies it;
      -- with OBS POST_BUILD per-component installs running under
      -- parallel make, concurrent copies race (busybox install
      -- reports File exists). Guard with a test so a repeat copy
      -- is a no-op in the same install run. The -D form still
      -- creates parent dirs on first copy.
      iw("\t$(Q)if [ ! -f " .. shell_quote(dest_for(dest) .. "/" .. fname) .. " ]; then install -D -m 644 " .. builddir .. "/" .. fname .. " " .. dest_for(dest) .. "/" .. fname .. "; fi\n")
      local _xcfg = tostring(gv("CMAKE_BUILD_TYPE") or "")
      if _xcfg ~= "" and export_has_config_targets(rec.export) then
        local _xbase = fname:match("^(.*)%.cmake$") or fname
        local _xfile = _xbase .. "-" .. _xcfg:lower() .. ".cmake"
        iw("\t$(Q)if [ ! -f " .. shell_quote(dest_for(dest) .. "/" .. _xfile) .. " ]; then install -D -m 644 " .. builddir .. "/" .. _xfile .. " " .. dest_for(dest) .. "/" .. _xfile .. "; fi\n")
      end
    end
  end
  iw("\n")
  if cc_json then cc_json:write("\n]\n"); cc_json:close() end
  mw_flush()
  prof("emit-pre-close")
  mk:close()
  -- Auxiliary metadata for tools such as real CPack that reload the build
  -- tree through cmake --build / cmake_install.cmake.
  do
    local _proj = get_var("CMAKE_PROJECT_NAME") or R.project_name or ""
    local _bt = tostring(get_var("CMAKE_BUILD_TYPE") or "")
    local _ip = tostring(get_var("CMAKE_INSTALL_PREFIX") or "")
    local _src = tostring(get_var("CMAKE_SOURCE_DIR") or CFAKE_SRCDIR or "")
    local _mkp = ""
    do
      local _h = io.popen("command -v make 2>/dev/null")
      if _h then _mkp = _h:read("*l") or ""; _h:close() end
    end
    if _mkp == "" then _mkp = "make" end
    local _cmk = "cmake"
    local function _cache_val(v)
      return tostring(v or ""):gsub("[%z\n\r]", " ")
    end
    local _cf = io.open(builddir .. "/CMakeCache.txt", "w")
    if _cf then
      _cf:write("CMAKE_GENERATOR:INTERNAL=Unix Makefiles\n")
      _cf:write("CMAKE_BUILD_TYPE:STRING=" .. _cache_val(_bt) .. "\n")
      _cf:write("CMAKE_INSTALL_PREFIX:PATH=" .. _cache_val(_ip) .. "\n")
      _cf:write("CMAKE_PROJECT_NAME:STATIC=" .. _cache_val(_proj) .. "\n")
      _cf:write("CMAKE_HOME_DIRECTORY:INTERNAL=" .. _cache_val(_src) .. "\n")
      _cf:write("CMAKE_MAKE_PROGRAM:FILEPATH=" .. _cache_val(_mkp) .. "\n")
      _cf:write("CMAKE_COMMAND:INTERNAL=" .. _cache_val(_cmk) .. "\n")
      _cf:close()
    end
    local _if = io.open(builddir .. "/cmake_install.cmake", "w")
    if _if then
      _if:write("# generated by cfake\n")
      _if:write("get_filename_component(_cfake_builddir \"${CMAKE_CURRENT_LIST_FILE}\" DIRECTORY)\n")
      _if:write("find_program(_cfake_make NAMES make)\n")
      _if:write("if(NOT _cfake_make)\n  set(_cfake_make \"make\")\nendif()\n")
      _if:write("execute_process(COMMAND \"${_cfake_make}\" install WORKING_DIRECTORY \"${_cfake_builddir}\" RESULT_VARIABLE _cfake_rc)\n")
      _if:write("if(NOT _cfake_rc EQUAL 0)\n  message(FATAL_ERROR \"cfake install failed\")\nendif()\n")
      _if:close()
    end
  end
  prof("emit-done")
  if _ep_on then io.stderr:write("PROFILE emit-buffer writes=" .. tostring(_mk_writes) .. " bytes=" .. tostring(_mk_total) .. " buf=1048576\n"); io.stderr:write("PROFILE emit-phases head=" .. string.format("%.2f", _ep_head) .. " src=" .. string.format("%.2f", _ep_src) .. " link=" .. string.format("%.2f", _ep_link) .. " nsrc=" .. tostring(_ep_nsrc) .. "\n"); io.stderr:write("PROFILE emit-gdeps read=" .. string.format("%.2f", _ep_read) .. " tgt=" .. string.format("%.2f", _ep_tgt) .. " closure=" .. string.format("%.2f", _ep_hclosure) .. " own=" .. string.format("%.2f", _ep_own) .. "\n"); io.stderr:write("PROFILE emit-gdeps2 resolve=" .. string.format("%.2f", _ep_hresolve) .. "\n"); io.stderr:write("PROFILE emit-srcabs calls=" .. tostring(_sa_calls) .. " genbuild=" .. tostring(_sa_gen) .. " exists=" .. tostring(_sa_exists) .. "\n") end

  -- ---------- EXPORT files (Q6): description only, no baked paths ----------
  local function pkg_module_for_target(t, tn)
    -- 1) explicit property, 2) the .pc file this project installs for it,
    -- 3) the target name itself mapped (libcjson project installs libcjson.pc)
    if t.props.CFAKE_PKGCONFIG_MODULE and t.props.CFAKE_PKGCONFIG_MODULE ~= "" then
      return t.props.CFAKE_PKGCONFIG_MODULE
    end
    local oname = out_name_of(t)
    -- look for an install(FILES ...pc) record mentioning this target's pc
    -- (best effort: any .pc installed by this project whose name contains oname)
    for _, rec in ipairs(R.installs or {}) do
      if rec.kind == "FILES" and rec.files then
        for _, f in ipairs(rec.files) do
          local base = basename(tostring(f))
          if base:sub(-3) == ".pc" then
            local mod = base:sub(1, -4)
            if mod == oname or mod == "lib" .. oname or mod == tn or mod == "lib" .. tn then return mod end
          end
        end
      end
    end
    return nil
  end
  for _, ex in ipairs(R.build_exports or {}) do
    local _ef = tostring(ex.file)
    if _ef:sub(1,1) ~= "/" then _ef = builddir .. "/" .. _ef end
    local _ns2 = ex.namespace or ""
    local _lines2 = { "# generated by cfake (build-tree export). Imported targets only.\n" }
    for _, tn in ipairs(ex.targets or {}) do
      local _rt = resolve_target(tn)
      local _t = targets[_rt]
      if _t then
        local _mod2 = pkg_module_for_target(_t, tn)
        local _plain2 = {}
        for _, x in ipairs(_t.link_libs or {}) do
          local sx = tostring(x)
          local rr = resolve_target(sx)
          if targets[rr] and not targets[rr].imported then _plain2[#_plain2+1] = _ns2 .. rr
          elseif targets[rr] and targets[rr].imported then _plain2[#_plain2+1] = sx
          elseif sx == "" then
          elseif sx:find("$<", 1, true) then _plain2[#_plain2+1] = sx
          elseif sx:sub(1,2) == "-l" then _plain2[#_plain2+1] = sx
          elseif sx:find("/", 1, true) then _plain2[#_plain2+1] = sx
          else _plain2[#_plain2+1] = "-l" .. sx end
        end
        local _ename2 = (_t.props and _t.props.EXPORT_NAME ~= nil and tostring(_t.props.EXPORT_NAME) ~= "") and tostring(_t.props.EXPORT_NAME) or tn
        _lines2[#_lines2+1] = "add_library(" .. _ns2 .. _ename2 .. " " .. (_t.type == "EXECUTABLE" and "EXECUTABLE" or _t.type) .. " IMPORTED)\n"
        local _props2 = {}
        if _mod2 then _props2[#_props2+1] = 'INTERFACE_PKGCONFIG_MODULE "' .. _mod2 .. '"' end
        if #_plain2 > 0 then _props2[#_props2+1] = 'INTERFACE_LINK_LIBRARIES "' .. table.concat(_plain2, ";") .. '"' end
        local _incs2 = {}
        for _, x in ipairs(_t.includes_pub or {}) do
          local sx = tostring(x)
          local _bi = sx:match("^%$<BUILD_INTERFACE:(.*)>$") or sx:match("^%$<BUILD_LOCAL_INTERFACE:(.*)>$")
          local _ii = sx:match("^%$<INSTALL_INTERFACE:(.*)>$")
          if _ii then sx = _ii elseif _bi then sx = _bi end
          if not sx:find(CFAKE_BUILDDIR, 1, true) and not sx:find(CFAKE_SRCDIR, 1, true) then _incs2[#_incs2+1] = sx end
        end
        if #_incs2 > 0 then _props2[#_props2+1] = 'INTERFACE_INCLUDE_DIRECTORIES "' .. table.concat(_incs2, ";") .. '"' end
        if #_props2 > 0 then _lines2[#_lines2+1] = "set_target_properties(" .. _ns2 .. _ename2 .. " PROPERTIES " .. table.concat(_props2, " ") .. ")\n" end
      end
    end
    local _d2 = dirname(_ef)
    if _d2 ~= "." and _d2 ~= "" then mkdir_p2(_d2) end
    local _f2 = assert(io.open(_ef, "w")); _f2:write(table.concat(_lines2, "")); _f2:close()
  end
  for _, ex in ipairs(R.exports or {}) do
    if not ex.name then goto continue_export end
    local fname = ex.name .. ".cmake"
    local destdir = nil; local ns = ""; local file = fname
    for _, rec in ipairs(R.installs or {}) do
      if rec.kind == "EXPORT_INSTALL" and rec.export == ex.name then
        destdir = rec.destination; ns = rec.namespace or ""; if rec.file then file = rec.file end
      end
    end
    if #((ex.targets or {})) == 0 then
      for _, rec2 in ipairs(R.installs or {}) do
        if rec2.kind == "TARGETS" and rec2.export == ex.name then
          for _, _tn in ipairs(rec2.targets or {}) do ex.targets[#ex.targets+1] = _tn end
        end
      end
    end
    -- plain library name for consumers without pkg-config: emit
    -- INTERFACE link to -l<output> so -lFoo::foo never reaches ld.
    if destdir then
      local lines = {}
      lines[#lines+1] = "# generated by cfake. Description only: ask $PKG_CONFIG first, then -l<name>.\n"
      lines[#lines+1] = "# Do not edit; the install prefix is deliberately not baked in here.\n"
      for _, tn in ipairs(ex.targets or {}) do
        local t = targets[resolve_target(tn)]
        if t then
          local mod = pkg_module_for_target(t, tn)
          local oname = out_name_of(t)
          local plainlibs = {}
          for _, x in ipairs(t.link_libs or {}) do
            local sx = tostring(x)
            local rr = resolve_target(sx)
            if targets[rr] and not targets[rr].imported then plainlibs[#plainlibs+1] = ns .. rr
            elseif targets[rr] and targets[rr].imported then plainlibs[#plainlibs+1] = sx
            elseif sx == "" then
            elseif sx:find("$<", 1, true) then plainlibs[#plainlibs+1] = sx
            elseif sx:sub(1,2) == "-l" then plainlibs[#plainlibs+1] = sx
            elseif sx:find("/", 1, true) then plainlibs[#plainlibs+1] = sx
            else plainlibs[#plainlibs+1] = "-l" .. sx end
          end
          local incs = {}
          for _, x in ipairs(t.includes_inst or {}) do
            local _ix = tostring(x)
            if _ix:sub(1,1) ~= "/" and _ix:sub(1,2) ~= "$" then _ix = "${_IMPORT_PREFIX}/" .. _ix:gsub("^/+", "") end
            incs[#incs+1] = _ix
          end
          for _, x in ipairs(t.includes_pub or {}) do
            local sx = tostring(x)
            local _bi = sx:match("^%$<BUILD_INTERFACE:(.*)>$") or sx:match("^%$<BUILD_LOCAL_INTERFACE:(.*)>$")
            local _ii = sx:match("^%$<INSTALL_INTERFACE:(.*)>$")
            if _ii then sx = _ii
            elseif _bi then sx = _bi end
            -- never bake build/source tree paths into an installed description;
            -- pkg-config Cflags (or the consumer's CPPFLAGS) carry the real -I.
            if not sx:find(CFAKE_BUILDDIR, 1, true) and not sx:find(CFAKE_SRCDIR, 1, true) then incs[#incs+1] = sx end
          end
          -- Define the imported target so config-mode consumers that
          -- include this file get usable targets. Flags stay name-based.
          local _ename = (t.props and t.props.EXPORT_NAME ~= nil and tostring(t.props.EXPORT_NAME) ~= "") and tostring(t.props.EXPORT_NAME) or tn
          lines[#lines+1] = "add_library(" .. ns .. _ename .. " " .. (t.type == "EXECUTABLE" and "EXECUTABLE" or t.type) .. " IMPORTED)\n"
          local props = {}
          if mod then props[#props+1] = 'INTERFACE_PKGCONFIG_MODULE "' .. mod .. '"' end
          -- One INTERFACE_LINK_LIBRARIES entry: the propagated libs, plus
          -- the library's own -l name so consumers can resolve it.
          local _is_iface = (t.type == "INTERFACE" or t.type == "INTERFACE_LIBRARY")
          if #plainlibs > 0 or (not mod and not _is_iface) then
            local _ll = {}
            for _, _lp in ipairs(plainlibs) do _ll[#_ll+1] = _lp end
            if (not mod) and (not _is_iface) and (not mod) and (#plainlibs == 0 or t.type == "STATIC" or t.type == "SHARED" or t.type == "MODULE" or t.type == "OBJECT") then
              _ll[#_ll+1] = "-l" .. tostring(oname or _ename)
            end
            if #_ll > 0 then props[#props+1] = 'INTERFACE_LINK_LIBRARIES "' .. table.concat(_ll, ";") .. '"' end
          end
          if not mod and not _is_iface then props[#props+1] = 'INTERFACE_LINK_DIRECTORIES "${_IMPORT_PREFIX}/lib"' end
          if #incs > 0 then props[#props+1] = 'INTERFACE_INCLUDE_DIRECTORIES "' .. table.concat(incs, ";") .. '"' end
          if #props > 0 then lines[#lines+1] = "set_target_properties(" .. ns .. _ename .. " PROPERTIES " .. table.concat(props, " ") .. ")\n" end
        end
      end
      local f = assert(io.open(builddir .. "/" .. file, "w"))
      f:write(table.concat(lines, ""))
      f:close()
      local _xcfg = tostring(R.get_var("CMAKE_BUILD_TYPE") or "")
      if _xcfg ~= "" and export_has_config_targets(ex.name) then
        local _xbase = file:match("^(.*)%.cmake$") or file
        local _xfile = _xbase .. "-" .. _xcfg:lower() .. ".cmake"
        local xf = assert(io.open(builddir .. "/" .. _xfile, "w"))
        xf:write("# generated by cfake. Configuration " .. _xcfg .. " target information.\n")
        xf:close()
      end
    end
    ::continue_export::
  end
  do
    local _pdir = builddir .. "/CMakeFiles/probes"
    os.execute("rm -rf -- '" .. _pdir:gsub("'", "'\\''") .. "' 2>/dev/null")
  end
  io.stdout:write("-- cfake: configured " .. (R.project_name or "project") .. " in " .. builddir .. "\n")
  io.stdout:write("-- cfake: build with: make -C " .. builddir .. "\n")

end

-- --list-vars mode: print every knob, write no build files.
-- One TSV line per knob: NAME<TAB>TYPE<TAB>VALUE<TAB>KIND<TAB>DOC
-- VALUE is the effective value (user -D wins, then project default).
-- Kind: option | dependent | cache | define (-D only) | builtin.
-- Dependent options also append " [if: <condition>]" to the doc field.
function repl_list_vars()
  local R = CFAKE_RESULT
  local meta = R.cache_meta or {}
  local order = R.cache_order or {}
  local seen_alias = {}
  -- user -D names first? No: registration order (project order) reads best.
  for _, name in ipairs(order) do
    local m = meta[name] or {}
    local val = ""
    local gv = R.get_var and R.get_var(name)
    if gv ~= nil then val = tostring(gv) else val = tostring((R.cache or {})[name] or "") end
    local ctype = m.type or ""
    if ctype == "" then
      -- guess a display type for -D-only knobs from the value shape
      local up = val:upper()
      if up == "ON" or up == "OFF" or up == "TRUE" or up == "FALSE" or up == "YES" or up == "NO" or val == "0" or val == "1" then ctype = "BOOL"
      else ctype = "STRING" end
    end
    local doc = (m.doc or ""):gsub("[\t\r\n]+", " ")
    if m.kind == "dependent" and m.cond and m.cond ~= "" then
      doc = doc .. " [if: " .. tostring(m.cond) .. "]"
    end
    if m.strings and #m.strings > 0 then
      doc = doc .. " [" .. table.concat(m.strings, ", ") .. "]"
    elseif ctype == "BOOL" then
      doc = doc .. " [ON, OFF]"
    end
    io.stdout:write(tostring(name) .. "\t" .. ctype .. "\t" .. val .. "\t" .. tostring(m.kind or "define") .. "\t" .. doc .. "\n")
    seen_alias[name] = true
  end
  -- knobs only in cache (set by probes/find modules without option()/CACHE):
  -- list them too, marked kind=cache, so nothing is hidden.
  local extra = {}
  for k in pairs(R.cache or {}) do if not seen_alias[k] then extra[#extra+1] = k end end
  table.sort(extra)
  for _, name in ipairs(extra) do
    local val = tostring(R.cache[name] or "")
    local up = val:upper()
    local ctype = "STRING"
    if up == "ON" or up == "OFF" or up == "TRUE" or up == "FALSE" or val == "0" or val == "1" then ctype = "BOOL" end
    io.stdout:write(tostring(name) .. "\t" .. ctype .. "\t" .. val .. "\tcache\t\n")
  end
  return 0
end
