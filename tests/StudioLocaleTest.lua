-- Strict packaging/format gate: compare every loaded locale with the actual base UI.
local env=setmetatable({},{__index=_G})
local reference,samples,read_language=assert(load(appSource..'\nreturn STR,LANGS.sample,LANGS.read','locale reference','t',env))()
local function signature(v)
  -- A literal percent in ordinary copy is allowed; matching real format specs is mandatory.
  local out={};for q in v:gmatch('%%[%-%+ #0%d%.]*[%%cdfiouxXeEfgGaAqs]') do out[#out+1]=q end
  return table.concat(out,'|')
end
-- Exercise the runtime reader against actual packaged text, using only
-- synthetic resource handles with the SDK's default line-reader semantics.
local function runtime_read(code,raw,declared_size)
  local closed=false
  local ctx={package={
    size=function(_,name)assert(name=='i18n-'..code..'.tsv');return declared_size or #raw end,
    open_text=function(_,name,opts)
      assert(name=='i18n-'..code..'.tsv' and opts==nil)
      local lines=raw:gmatch('(.-)\n')
      return {read_line=function()return lines()end,close=function()closed=true end}
    end,
  }}
  local result=read_language(ctx,code)
  assert(closed,code..' runtime locale handle not closed')
  return result
end
local total=0
-- The generated stock-drain profile adds exactly one UI message. Pinned
-- Studio and Global Store inputs must retain their original locale surface.
local generated=catalogHealthCandidate==true
local expected=generated and 340 or 339
assert((reference.sync_ack_unknown~=nil)==generated,
  'unexpected generated stock receipt message coverage')
for _,code in ipairs{'uk','be','uz','ky','tg','hy','ka','az','tk','ro'} do
  local dict=readLocaleFixture(code);local count=0
  local raw=testResource('i18n-'..code..'.tsv')
  local loaded=assert(runtime_read(code,raw),code..' valid locale rejected by runtime')
  for key,value in pairs(dict) do assert(loaded[key]==value,code..'/'..key..' runtime readback mismatch') end
  for key in pairs(loaded) do assert(dict[key],code..'/'..key..' runtime returned unknown key') end
  local first,rest=raw:match('^([^\n]+\n)(.+)$');assert(first and rest)
  local second,tail=rest:match('^([^\n]+\n)(.+)$');assert(second and tail)
  assert(not runtime_read(code,rest),code..' missing key accepted')
  assert(not runtime_read(code,first..first..tail),code..' duplicate replacing a key accepted')
  assert(not runtime_read(code,'unknown_fixture\tno\n'..rest),code..' unknown replacing a key accepted')
  assert(not runtime_read(code,raw..'unknown_fixture\tno\n'),code..' extra key accepted')
  assert(not runtime_read(code,'malformed\n'..rest),code..' malformed row accepted')
  assert(not runtime_read(code,raw,#raw+1),code..' truncated package accepted')
  for key,base in pairs(reference) do
    local t=dict[key];assert(#key+1+#t<=512,code..'/'..key..' exceeds SDK default read_line')
    assert(type(t)=='string' and t:match('%S') and utf8.len(t),code..'/'..key..' missing or not UTF-8')
    local sample=samples[code];assert(sample and #sample<256,code..' SDK preview sample too long')
    for _,cp in utf8.codes(t) do assert(sample:find(utf8.char(cp),1,true),code..' missing font sample character '..utf8.char(cp)) end
    assert(signature(t)==signature(base[1]),code..'/'..key..' format mismatch')
    count=count+1
  end
  for key in pairs(dict) do assert(reference[key],code..'/'..key..' unknown') end
  assert((dict.sync_ack_unknown~=nil)==generated,code..' unexpected stock receipt message coverage')
  assert(count==expected,'update expected language coverage after deliberate UI copy changes');total=total+count
end
assert(total==expected*10)
assert(signature('%d %s %%')=='%d|%s|%%' and signature('%s %d')~='%d|%s','format signature gate')
print('PASS: '..total..' UTF-8 native localized messages with exact ordered format signatures; runtime readback and strict rejection')
