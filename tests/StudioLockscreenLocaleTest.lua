-- Offline contract test. The runner injects the exact source as lockscreenSource.
-- No calls to the foreground app, network, device, storage writer or Studio.
assert(type(lockscreenSource) == 'string')
local checks=0
-- Bounds are golden physical pixels, independent of the app's rounding logic.
local cards={
 x4_pro={480,800,0,480},x4_classic={480,800,0,480},
 neo={552,768,45,461},x6={758,1024,72,614},
}
local sample = {
 en={'Open YBX','Could not'},ru={'Откройте','Не удалось'},kk={'YBX қолданбасын','Суретті'},
 uk={'Відкрийте','Не вдалося'},be={'Адкрыйце','Не ўдалося'},uz={'YBX ilovasini','Rasmni'},
 ky={'YBX колдонмосун','Сүрөттү'},tg={'YBX-ро','Тасвир'},hy={'Բացեք','Պատկերը'},
 ka={'გახსენით','სურათის'},az={'YBX tətbiqini','Şəkli'},tk={'YBX programmasyny','Suraty'},
 ro={'Deschide','Imaginea'},
}
local function run(profile,saved,system,which,expected,note,stock)
 local width,height,left,card_width=table.unpack(cards[profile])
 local encoded,src={},{}
 local texts,probes={},{}
 local is_ok=which=='success'
 local invalid=which=='no_image'
 local lockbytes
 if which=='inverted_failed' then
   -- 62-byte fake header + a complete 480x800 mono frame; the sleep-card
   -- reader is stubbed at its module boundary (not a BMP validator test).
   lockbytes=string.rep('\0',25)..'\255'..string.rep('\0',36+48000)
 else lockbytes='not a decodable frame' end
 local module={width=480,height=800,current=function()
   if which=='missing' then return nil end
   return {bytes=lockbytes}
 end}
 local env=setmetatable({require=function(module_name)
   if module_name=='app.viewport' then return require(module_name) end
   assert(module_name=='app.sleep_card')
   return module
 end},{__index=_G})
 assert(load(lockscreenSource,'YBX lock','t',env))()
 local font={line_height=24};if not stock then font.px=24 end
 local ctx={state=saved and {lang=saved} or {}, i18n=system and {locale=system} or nil,
   lock={reason='timer'},storage={},json={}, screen={width=width,height=height},
   device={model=profile},capabilities={image_decode=(is_ok or which=='draw_failed')},
   image={decode=function()return encoded end},package={image=function()return nil end},
   fonts={medium=font,size=function(_,px,text)
     assert(px==24 and utf8.len(text) and #text<=256 and #text>0)
     probes[#probes+1]=text;return font
   end},
 }
 if which=='inverted_failed' then
   ctx.layers={create=function()return {set_bits=function(_,bytes)assert(#bytes==48000);return true end,release=function()end} end}
 end
 ctx.net=setmetatable({},{__index=function()error('must not fetch')end})
 ctx.save_state=function()error('must not change state')end
 local drawn
 local g={clear=function()end,image=function(_,img,x,y,opts)
   drawn={image=img,x=x,y=y,opts=opts}
   if is_ok then return end
   return nil,'test_draw_failure'
 end,text=function()end,text_box=function(_,x,y,w,h,t,o)
   assert(x==20 and w==width-40 and y+h<=height and o.font==font and o.wrap=='word')
   texts[#texts+1]=t
 end}
 env.on_load(ctx);env.on_draw(ctx,g)
 if is_ok then
   assert(#texts==0 and #probes==0,'healthy card should bypass all fallback text and font requests')
   assert(drawn and drawn.image==encoded and drawn.x==left and drawn.y==0)
   if width==480 then assert(drawn.opts==nil,'X4 stays native')
   else assert(drawn.opts.w==card_width and drawn.opts.h==height,'sleep card size') end
 else
   local expected_prefix=sample[expected][note]
   assert(#texts==1 and #probes==1 and (stock or probes[1]==texts[1]), 'probe and rendered text differ')
   assert(texts[1]:sub(1,#expected_prefix)==expected_prefix,profile..': '..tostring(saved)..' '..which..' → '..texts[1])
 end
 checks=checks+1
end
for _,p in ipairs{'x4_pro','x4_classic','neo','x6'} do
 for lang in pairs(sample) do
   run(p,lang,'en','missing',lang,1)
   run(p,lang,'en','no_image',lang,2)
   run(p,lang,'en','inverted_failed',lang,2)
   run(p,lang,'en','draw_failed',lang,2)
   run(p,lang,'en','success')
 end
 for _,code in ipairs{'hy','ka'} do
   run(p,code,'en','missing','en',1,true)
   run(p,code,'ru','draw_failed','ru',2,true)
 end
 run(p,'ua','en','missing','uk',1);run(p,'UK_UA','en','missing','uk',1)
 run(p,nil,'en','missing','en',1);run(p,nil,'zh','missing','ru',1)
 run(p,nil,'kk','missing','ru',1);run(p,'???','en','missing','en',1)
 run(p,{},nil,'missing','ru',1)
end
print(('PASS: %d offline lock-screen locale/renderer contract scenarios'):format(checks))
