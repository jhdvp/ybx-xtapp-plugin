-- Synthetic firmware only. All session identifiers and books belong to this fixture.
local function clone(x)
  if type(x)~='table' then return x end;local y={};for k,v in pairs(x)do y[k]=clone(v) end;return y
end
local seed={lang='en',token='LOCAL-FIXTURE',event_owner=string.rep('a',32),downloads={{id='book',file='demo.epub',title='Offline fixture',author=''}}}
local function rig()
  local persisted=clone(seed);local files={['demo.epub']='fictional ebook'}
  local h={network={},wfail=false,sfail=false,failafter=false,ctx=nil,refresh=true,upload=true,stop_calls={}};files['ybx-stock-sleep.json']='test-settings';local env,g,rows
  local function boot()
    env=setmetatable({},{__index=_G});assert(load(appSource,'revoke-fixture','t',env))()
    local font={size=20,measure=function(_,s)return (utf8.len(s) or #s)*10 end}
    local store={size=function(_,n)return files[n] and #files[n] end,read=function(_,n)return files[n] end,
      write=function(_,n,value)if n=='ybx-stock-sleep.json' then h.stop_calls.stock=(h.stop_calls.stock or 0)+1 end;if h.wfail and n=='ybx-stock-sleep.json' then return nil,'io_error' end;files[n]=value;return true end,
      remove=function(_,n)files[n]=nil;return true end}
    local ctx={state=clone(persisted),fonts={small=font,medium=font,large=font},files=store,storage=store,
      clock={millis=function()return 0 end,now=function()return {epoch_sec=0} end},json={encode=function()return '{}' end,decode=function()return {} end},
      set_tick=function()end,invalidate=function()end,quit=function()end,package={image=function()return nil end},
      net={keep_wifi=function()end,request=function(_,opts,cb) h.network[#h.network+1]={url=opts.url,cb=cb,auth=opts.headers and opts.headers.Authorization};return {cancel=function()end} end},
      crosspoint_sleep_refresh=function(v)h.stop_calls.refresh=(h.stop_calls.refresh or 0)+1;if h.failrefresh then error('synthetic stop failure') end;h.refresh=v~=nil;return true end,
      crosspoint_reader_upload=function(v)h.stop_calls.upload=(h.stop_calls.upload or 0)+1;if h.failupload then return nil,'io_error' end;h.upload=v~=nil;return true end,
      save_state=function(self)if h.sfail or (h.failafter and self.state.revoke_state~='pending') then return nil,'io_error' end;persisted=clone(self.state);return true end}
    h.ctx=ctx
    g={clear=function()rows={} end,rect=function()end,line=function()end,image=function()end,text=function(_,x,y,v)rows[#rows+1]=v end}
    env.on_load(ctx)
  end
  function h.draw()env.on_draw(h.ctx,g);return table.concat(rows,' ')end
  function h.click(label)
    h.draw()
    local bs;for i=1,60 do local k,v=debug.getupvalue(env.on_input,i);if k=='buttons'then bs=v;break end end
    for _,b in ipairs(bs or {}) do if b.label==label then env.on_input(h.ctx,{type='pointer',gesture='tap',phase='up',x=b.x+b.w/2,y=b.y+b.h/2});return end end
    error('missing control '..label..': '..h.draw())
  end
  function h.start()h.click('Settings');h.click('Account');h.click('Disconnect this device');h.click('Disconnect') end
  function h.ack(code)local x=h.network[#h.network];assert(x and x.url:find('/auth/revoke',1,true) and x.auth=='Bearer LOCAL-FIXTURE');x.cb(h.ctx,{status=code,body='',headers={}}) end
  function h.jobs()return files['ybx-stock-sleep.json']~='',h.refresh,h.upload end
  function h.rearm_fixture()files['ybx-stock-sleep.json']='test-settings';h.refresh=true;h.upload=true end
  function h.safe()assert(persisted.token=='' and h.ctx.state.token=='' and files['demo.epub']=='fictional ebook' and #h.ctx.state.downloads==1);end
  function h.count()local n=0;for _,p in ipairs(h.network)do if p.url:find('/auth/revoke',1,true) then n=n+1 end end;return n end
  function h.tick()env.on_tick()end
  function h.auto(dialog)
    h.ctx.clock.now=function()return {epoch_sec=1796950000}end
    h.ctx.json.decode=function(_,body)
      if body=='catalog' then return {items={},warnings={}} end
      if body=='offer' then return {app='ybx-xtapp',channel='gancao',min_api='2.26',version='1.7.4',
        url='/xtapp/YBX-1.7.4.xtapp',size=128,sha256=string.rep('a',64)} end
      return {}
    end
    if dialog then h.ctx.capabilities={dialog=true};h.ctx.dialog={confirm=function(_,opts,fn)h.confirm=fn end} end
    h.tick();local catalog=h.network[#h.network];assert(catalog and catalog.url:find('/catalog/',1,true))
    catalog.cb(h.ctx,{status=200,body='catalog',headers={}})
    local req=h.network[#h.network];assert(req.url:find('/xtapp/gancao/latest.json',1,true) and not req.auth)
    return function()req.cb(h.ctx,{status=200,body='offer',headers={}})end
  end
  function h.leave()env.on_leave(h.ctx)end
  h.boot=boot;boot();return h
end
local h=rig();h.sfail=true;h.start();assert(h.count()==0 and h.ctx.state.token=='LOCAL-FIXTURE' and h.draw():find('account unchanged',1,true))
local function jobs(h,a,b,c)local x,y,z=h.jobs();assert(x==a and y==b and z==c,'wrong producer states')end
-- Any one native or stock failure must not block the other two. Started offline
-- jobs are cleanly test-only booleans. No real net calls, keys or accounts.
for _,fault in ipairs{'wfail','failrefresh','failupload'}do
 h=rig();h[fault]=true;h.start();h.safe();jobs(h,fault=='wfail',fault=='failrefresh',fault=='failupload')
 h.ack(204);assert(h.ctx.state.revoke_state=='confirmed' and h.draw():find('Local cleanup',1,true) and h.draw():find('Background jobs',1,true));jobs(h,fault=='wfail',fault=='failrefresh',fault=='failupload')
 h.boot();h.safe();assert(h.ctx.state.revoke_state=='confirmed' and h.count()==1)
 h.click('Downloaded books');assert(h.draw():find('Offline fixture',1,true))
 h[fault]=false;h.boot();h.safe();jobs(h,false,false,false)
 assert(not h.ctx.state.revoke_state and h.count()==1 and h.draw():find('disconnected',1,true))
end
for _,status in ipairs{0,200,201,202,203,205,206,401,403,404,429,503} do
 h=rig();h.start();h.safe();jobs(h,false,false,false)
 h.ack(status);h.safe();assert(h.ctx.state.revoke_state=='pending' and h.count()==1)
 h.rearm_fixture();h.boot();h.safe();h.tick();jobs(h,false,false,false);assert(h.draw():find('not confirmed',1,true))
 h.click('Finish local cleanup');h.safe();assert(not h.ctx.state.revoke_state and h.count()==1)
end
h=rig();h.wfail=true;h.start();h.ack(202);h.safe();assert(h.draw():find('not confirmed',1,true) and h.draw():find('Background jobs',1,true));jobs(h,true,false,false)
h.wfail=false;h.click('Finish local cleanup');h.safe();jobs(h,false,false,false);assert(h.count()==1)
h=rig();h.start();h.failafter=true;h.ack(204);h.safe();assert(h.draw():find('Local cleanup',1,true));h.boot();h.safe()
assert(h.draw():find('not confirmed',1,true));h.failafter=false;h.click('Finish local cleanup');h.safe();assert(h.count()==1)
h=rig();h.start();h.rearm_fixture();h.boot();h.safe();h.tick();jobs(h,false,false,false);assert(h.count()==1 and h.draw():find('not confirmed',1,true))
h=rig();h.start();h.ack(204);h.safe();jobs(h,false,false,false);assert(h.count()==1 and not h.ctx.state.revoke_state and h.draw():find('disconnected',1,true))
local copy=require('app.revoke_copy');for _,c in ipairs{'en','ru','kk','uk','be','uz','ky','tg','hy','ka','az','tk','ro'}do
  assert(copy.finish[c] and copy.confirm[c] and copy.background[c]);assert(type(copy.confirmed[c])=='string' and utf8.len(copy.confirmed[c]));assert(type(copy.unknown[c])=='string' and utf8.len(copy.unknown[c]))
end
print('PASS: revoke quarantine before remote I/O; no stale session after confirmed revoke, loss of confirmation, power loss or failed cleanup; offline EPUB and safe local retry')

-- Full crossing from catalog callback -> background manifest callback and manual
-- disconnect -> later HTTP completion; no test shortcut into app internals.
local function warning(h) return h.draw():find('not confirmed',1,true)~=nil end
for _,native in ipairs{false,true} do
  local x=rig();local reply=x.auto(native)
  x.start();x.ack(503);assert(warning(x))
  reply();assert(warning(x),'late automatic OTA must not hide uncertain disconnect')
  assert(not x.ctx.state.update_available and not x.ctx.state.update_checked_at and not x.confirm,
    'discard stale result, no new dialog or persistence')
  x.safe();x.click('Finish local cleanup');assert(warning(x),'keep local-only result after acknowledgement')
  assert(x.count()==1)
  -- Non-interfering control: normal automatic offers still appear.
  local y=rig();local deliver=y.auto(native);deliver()
  if native then assert(y.confirm);y.confirm(y.ctx,true) end
  assert(y.draw():find('Download update',1,true),'signed-in user still sees automatic OTA')
end
for _,yes in ipairs{true,false} do
  local x=rig();local deliver=x.auto(true);deliver();assert(x.confirm)
  x.start();x.ack(503);assert(warning(x));x.confirm(x.ctx,yes)
  assert(warning(x) and not x.ctx.state.update_skip_version,'stale native dialog cannot navigate or snooze')
  x.click('Finish local cleanup');x.confirm(x.ctx,yes)
  assert(warning(x) and not x.ctx.state.update_skip_version,'clearing quarantine must not revive old dialog')
  local y=rig();local old=y.auto(true);old();local delayed=y.confirm;y.leave();y.boot()
  delayed(y.ctx,yes);assert(not y.ctx.state.update_skip_version and not y.draw():find('Download update',1,true))
end
do
  local x=rig();local deliver=x.auto(false);x.start();x.ack(204);assert(x.draw():find('disconnected',1,true))
  deliver();assert(x.draw():find('disconnected',1,true) and not x.ctx.state.update_available)
  local z=rig();local late=z.auto(false);z.click('Settings');z.click('Account')
  z.click('Sign out on this reader');z.click('Sign out');assert(z.ctx.state.token=='')
  late();assert(not z.ctx.state.update_available and not z.draw():find('Download update',1,true),'local sign-out also invalidates old offer')
  local y=rig();local good=y.auto(true);good();y.confirm(y.ctx,false)
  assert(y.ctx.state.update_skip_version=='1.7.4','normal native Later stays functional')
end
print('PASS: automatic OTA and delayed native yes/no cannot hide revoke recovery or revive an invalidated session; normal automatic offers still work')
