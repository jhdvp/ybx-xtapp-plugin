const fs=require('fs');const path=require('path');const {LuaFactory}=require('wasmoon');
(async()=>{const root=path.resolve(__dirname,'../source/ybx-studio');const lua=await new LuaFactory().createEngine();try{
for(const f of ['index.lua','lockscreen.lua','app/sync.lua','app/reading.lua','app/sleep_card.lua','app/diagnostics.lua','app/updater.lua','app/revoke_copy.lua']){const code=fs.readFileSync(path.join(root,f),'utf8');lua.global.set('sourceText',code);await lua.doString('assert(load(sourceText))');}
const manifest=JSON.parse(fs.readFileSync(path.join(root,'manifest.json')));const app=fs.readFileSync(path.join(root,'index.lua'),'utf8');if(!app.includes(`local VERSION = '${manifest.version}'`))throw Error('Version mismatch');
for(const name of ['sync','diagnostics','updater','reading','sleep_card','revoke_copy']) await lua.doString('package.preload["app.'+name+'"]=function()\n'+fs.readFileSync(path.join(root,'app/'+name+'.lua'),'utf8')+'\nend');
for (const name of fs.readdirSync(path.join(root,'app')).filter(f=>/^locale_[a-z]+\.lua$/.test(f))) {
  const key=name.slice(0,-4), src=fs.readFileSync(path.join(root,'app',name),'utf8');
  await lua.doString('package.preload["app.'+key+'"]=function()\n'+src+'\nend');
}
lua.global.set('testResource',name=>fs.readFileSync(path.join(root,'data',name),'utf8'));
await lua.doString(`function readLocaleFixture(code)
 local raw=testResource('i18n-'..code..'.tsv');local dict={}
 for k,v in raw:gmatch('([^\\t\\n]+)\\t([^\\n]+)\\n') do dict[k]=v end;return dict
end`);
lua.global.set('appSource',app);lua.global.set('lockscreenSource',fs.readFileSync(path.join(root,'lockscreen.lua'),'utf8'));
for(const name of ['StudioLocaleTest.lua','StudioLockscreenLocaleTest.lua','StudioInputTest.lua','StudioRevokeRecoveryTest.lua','StudioSyncTest.lua','StudioDiagnosticsTest.lua','StudioUpdaterTest.lua','StudioCatalogTransferTest.lua','StudioVisualLayoutTest.lua']) await lua.doString(fs.readFileSync(path.join(__dirname,name),'utf8'));console.log('PASS: all cloud Lua files parse; manifest/code version agree');
}finally{lua.global.close();}})().catch(e=>{console.error(e);process.exit(1)});
