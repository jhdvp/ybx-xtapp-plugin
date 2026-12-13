-- XTApp 2.26 §§08,26: hash observed raw bytes, never the parsed rows.
-- This is NOT the .xtapp digest. Bind the observed run to an independently
-- hashed official export before accepting any release evidence.
local limits={
  {'uk',28672},{'be',24576},{'uz',16384},{'ky',24576},{'tg',28672},
  {'hy',28672},{'ka',36864},{'az',20480},{'tk',16384},{'ro',20480}
}
local function digest(ctx,tag,limit)
  local name='i18n-'..tag..'.tsv'
  local n=ctx.package:size(name)
  if type(n)~='number' or n<1 or n>limit or n%1~=0 then return nil end
  local bytes=ctx.package:read(name)
  if type(bytes)~='string' or #bytes~=n or bytes:sub(-1)~='\n' then return nil end
  local raw=ctx.hash:sha256(bytes)
  if type(raw)~='string' or #raw~=32 then return nil end
  local hex=ctx.hex:encode(raw)
  if type(hex)=='string' and #hex==64 and hex:match('^[0-9a-f]+$') then return hex end
end
return function(ctx,version)
  local parts={'YBX-TSV1',version}
  for i,file in ipairs(limits) do
    local hash=digest(ctx,file[1],file[2])
    if not hash then return nil,file[1] end
    parts[i+2]=file[1]..'='..hash
  end
  return table.concat(parts,'|')
end
