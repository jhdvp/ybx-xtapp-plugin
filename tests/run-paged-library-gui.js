// Use the repo's pinned Wasmoon/Lua runtime; no device, firmware, network or real SD writes.
const fs = require('fs');
const path = require('path');
const { LuaFactory } = require('wasmoon');

async function run(factory, root, count, mode) {
  const lua = await factory.createEngine();
  try {
    const mods = path.join(root, 'app');
    if (fs.existsSync(mods)) for (const f of fs.readdirSync(mods)) {
      if (!/^[a-z_]+\.lua$/.test(f)) continue;
      lua.global.set('moduleSource', fs.readFileSync(path.join(mods, f), 'utf8'));
      await lua.doString(`package.preload["app.${f.slice(0, -4)}"]=assert(load(moduleSource,"@app/${f}"))`);
    }
    lua.global.set('appSource', fs.readFileSync(path.join(root, 'index.lua'), 'utf8'));
    lua.global.set('profileRoot', root);
    lua.global.set('oldCount', count);
    lua.global.set('hostMode', mode);
    await lua.doString("arg={profileRoot,oldCount,hostMode}");
    await lua.doString(fs.readFileSync(path.join(__dirname, 'PagedLibraryGuiTest.lua'), 'utf8'));
  } finally { lua.global.close(); }
}

(async () => {
  const stage = process.argv[2];
  const count = Number(process.argv[3] || 32);
  if (!stage || !Number.isInteger(count) || count < 1 || count > 32)
    throw Error('usage: node tests/run-paged-library-gui.js STAGED_PROFILES_ROOT [OLD_BOOKS=32]');
  const factory = new LuaFactory();
  for (const profile of ['ybx', 'ybx-studio'])
    for (const mode of ['stock', 'crosspoint']) await run(factory, path.resolve(stage, profile), count, mode);
})().catch(err => { console.error(err); process.exitCode = 1; });
