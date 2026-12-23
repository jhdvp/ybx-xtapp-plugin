-- Runs the staged API 2.26 app (on_load, catalog, settings, button/key callbacks).
-- Fixture and its pointer/key geometry are shared with normal Studio layout tests.
function exerciseStoreProfile(fixture)
  local function requests(h)
    local list={}
    for _,q in ipairs(h.pending) do
      if q.opts.url:find('/xtapp/',1,true) then list[#list+1]=q.opts.url end
    end
    return list
  end
  local cases=0
  for _,device in ipairs{'X4 Pro','X4 Classic'} do
    for _,p in ipairs{'/AppFiles/u-b32d2851','/AppFiles/ybx','/AppFiles/foreign','/AppFiles/u-b32d2851-x',false} do
      local h=fixture(device,'en',false,{filesPath=p or nil})
      local state=h.ctx.state
      assert(state.token=='synthetic-visual-test')
      h.files['synthetic-book.epub']='read-before-upgrade'
      local bytes='XTAP'..string.rep('x',4092)
      local filename='YBX-9.0.0.xtapp'
      h.ctx.files.read=function(_,n,offset,len)
        local data=h.files[n]
        return data and offset and len and data:sub(offset+1,offset+len) or data
      end
      state.update_ready={version='9.0.0',file=filename,size=#bytes}
      h.files[filename]=bytes
      if p~='/AppFiles/ybx' then
        state.update_available={version='9.0.0',url='/xtapp/'..filename,size=#bytes,sha256=string.rep('a',64)}
      else h.ctx.clock.now=function()return {epoch_sec=0} end end
      h.load_catalog()
      h.activate(430,38);h.activate(220,390);h.activate(220,399)
      local has_ready=h.words(0,480,570,640):find('How to install',1,true)~=nil
      assert(has_ready==(p=='/AppFiles/ybx'),'an otherwise-valid, cached ready file must be hidden only on foreign/Store origins')
      h.activate(220,540)
      local shown=h.words(0,480,100,690)
      assert(#requests(h)==0,'unexpected startup or navigation request')
      if p=='/AppFiles/ybx' then
        assert(shown:find('Check for update',1,true),shown)
        h.activate(210,650)
        local r=requests(h);assert(#r==1 and r[1]:match('/xtapp/gancao/latest%.json%?v=1%.7%.5$'),table.concat(r,' '))
      else
        local copy=p=='/AppFiles/u-b32d2851' and 'InkApp' or 'source unknown'
        assert(shown:find(copy,1,true) and not shown:find('Check for update',1,true),shown)
        if device=='X4 Pro' then h.tap(210,650);h.tap(210,575) end
        h.activate(210,730)
        assert(#requests(h)==0,'Store/unknown must not check or download sideload packages')
        assert(h.files[filename]==bytes,'must not erase stored files')
      end
      assert(state.lang=='en' and state.token=='synthetic-visual-test')
      assert(h.files['synthetic-book.epub']=='read-before-upgrade')
      cases=cases+1
    end
  end
  local copy=require('app.store_update_help');local seen={}
  for _,l in ipairs{'en','ru','kk','uk','be','uz','ky','tg','hy','ka','az','tk','ro'} do
    local msg=copy(l,true);assert(msg:find('InkApp',1,true) and not seen[msg] and copy(l,false)~=msg,l);seen[msg]=true
  end
  print(('PASS: %d Global Store / sideload / missing and foreign identity cases; 13 locales'):format(cases))
end
