-- Strict packaging/format gate: compare every loaded locale with the actual base UI.
local env=setmetatable({},{__index=_G})
local reference,samples=assert(load(appSource..'\nreturn STR,LANGS.sample','locale reference','t',env))()
local function signature(v)
  -- A literal percent in ordinary copy is allowed; matching real format specs is mandatory.
  local out={};for q in v:gmatch('%%[%-%+ #0%d%.]*[%%cdfiouxXeEfgGaAqs]') do out[#out+1]=q end
  return table.concat(out,'|')
end
local total=0
for _,code in ipairs{'uk','be','uz','ky','tg','hy','ka','az','tk','ro'} do
  local dict=readLocaleFixture(code);local count=0
  for key,base in pairs(reference) do
    local t=dict[key];assert(#key+1+#t<=512,code..'/'..key..' exceeds SDK default read_line')
    assert(type(t)=='string' and t:match('%S') and utf8.len(t),code..'/'..key..' missing or not UTF-8')
    local sample=samples[code];assert(sample and #sample<256,code..' SDK preview sample too long')
    for _,cp in utf8.codes(t) do assert(sample:find(utf8.char(cp),1,true),code..' missing font sample character '..utf8.char(cp)) end
    assert(signature(t)==signature(base[1]),code..'/'..key..' format mismatch')
    count=count+1
  end
  for key in pairs(dict) do assert(reference[key],code..'/'..key..' unknown') end
  assert(count==339,'update expected language coverage after deliberate UI copy changes');total=total+count
end
assert(total==3390)
assert(signature('%d %s %%')=='%d|%s|%%' and signature('%s %d')~='%d|%s','format signature gate')
print('PASS: '..total..' UTF-8 native localized messages with exact ordered format signatures')
