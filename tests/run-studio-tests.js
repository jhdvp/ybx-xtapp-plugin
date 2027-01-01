const fs=require('fs');const path=require('path');const {LuaFactory}=require('wasmoon');
(async()=>{const args=process.argv.slice(2);
if(args.length && (args.length!==2 || !['--global-store','--candidate'].includes(args[0])))throw Error('Usage: run-studio-tests.js [--global-store|--candidate generated-dir]');
const staged=args.length===2,root=staged?path.resolve(args[1]):path.resolve(__dirname,'../source/ybx-studio');const lua=await new LuaFactory().createEngine();try{
for(const f of ['index.lua','lockscreen.lua']){const code=fs.readFileSync(path.join(root,f),'utf8');lua.global.set('sourceText',code);await lua.doString('assert(load(sourceText))');}
const manifest=JSON.parse(fs.readFileSync(path.join(root,'manifest.json')));const app=fs.readFileSync(path.join(root,'index.lua'),'utf8');if(!app.includes(`local VERSION = '${manifest.version}'`))throw Error('Version mismatch');
// Compile every packaged module as its own chunk, including lock-screen dependencies.
for (const file of fs.readdirSync(path.join(root,'app')).filter(f=>/^[a-z_]+\.lua$/.test(f))) {
  lua.global.set('moduleSource',fs.readFileSync(path.join(root,'app',file),'utf8'));
  const key='app.'+file.slice(0,-4);
  await lua.doString(`package.preload["${key}"]=assert(load(moduleSource,"@app/${file}"))`);
}
await lua.doString('moduleSource=nil');
lua.global.set('testResource',name=>fs.readFileSync(path.join(root,'data',name),'utf8'));
await lua.doString(`function readLocaleFixture(code)
 local raw=testResource('i18n-'..code..'.tsv');local dict={}
 for k,v in raw:gmatch('([^\\t\\n]+)\\t([^\\n]+)\\n') do dict[k]=v end;return dict
end`);
if(args[0]==='--candidate') lua.global.set('fixtureAppVersion',manifest.version);
lua.global.set('catalogHealthCandidate',args[0]==='--candidate');lua.global.set('appSource',app);lua.global.set('lockscreenSource',fs.readFileSync(path.join(root,'lockscreen.lua'),'utf8'));
if(args[0]==='--global-store' && (manifest.app_id!=='u-b32d2851' || manifest.api!=='2.26'))throw Error('Not a Global Store profile');
for(const name of args[0]==='--global-store'?['StudioStoreUpdateProfileTest.lua','StudioVisualLayoutTest.lua']:['StudioLocaleTest.lua','StudioLockscreenLocaleTest.lua','StudioInputTest.lua','StudioRevokeRecoveryTest.lua','StudioSyncTest.lua','StudioDiagnosticsTest.lua','StudioUpdaterTest.lua','StudioCatalogTransferTest.lua','StudioVisualLayoutTest.lua']) await lua.doString(fs.readFileSync(path.join(__dirname,name),'utf8'));if(args[0]==='--candidate') await lua.doString(fs.readFileSync(path.join(__dirname,'StockPositionLedgerTest.lua'),'utf8'));console.log('PASS: all cloud Lua files parse; manifest/code version agree');
}finally{lua.global.close();}})().catch(e=>{console.error(e);process.exit(1)});
