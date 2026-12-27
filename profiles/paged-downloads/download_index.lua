-- Private SD index. The active bank and small membership filters are committed with
-- app state. A partial write to the inactive bank cannot replace a live page.
-- The old inline format is still used for small libraries. EPUBs never move.
function F.mount_downloads(ctx, valid_file)
  local s,store=ctx.state,ctx.storage
  local I={};local per,span,maxpages=8,33,240 -- two private files per page; host quota is 512 files
  local cached_page,cached_rows,cached_key
  local blocked=false
  local function norm(v)return type(v)=='string' and v:lower():match('^%s*(.-)%s*$') or '' end
  local function bits(v)
    local h=5381;for i=1,#v do h=(h*33+v:byte(i))&0xffffffff end
    return (1<<(h%32))|(1<<((h>>12)%32))
  end
  -- FAT uses case-insensitive single-character mappings (including non-ASCII).
  -- A shape can overmatch, never authorize opening by a guessed filename.
  local function shape(name)
    local out={}
    for _,cp in utf8.codes(name)do
      if cp<128 and not (cp>=65 and cp<=90 or cp>=97 and cp<=122) then out[#out+1]=string.char(cp)
      else out[#out+1]='?' end
    end
    return table.concat(out)
  end
  -- Detect valid-looking stale/wrong payloads as well as truncation. This is a
  -- small corruption checksum, not a signature or an authorization credential.
  local function check(raw)
    local h=2166136261
    for i=1,#raw do h=((h~raw:byte(i))*16777619)&0xffffffff end
    return string.format('%08x',h)
  end
  local function valid(b)
    return type(b)=='table' and type(b.id)=='string' and #b.id<=256 and valid_file(b.file)
      and type(b.title)=='string' and #b.title<=256 and type(b.author)=='string' and #b.author<=256
      and (b.link_title==nil or (type(b.link_title)=='string' and #b.link_title<=384))
      and (b.link_author==nil or (type(b.link_author)=='string' and #b.link_author<=256))
      and (b.launched==nil or (type(b.launched)=='string' and #b.launched==32))
  end
  local function directory()return s.download_pages end
  local function entry(d,p)return d:sub((p-1)*span+1,p*span) end
  local function count(e)return (e:byte()-65)%9 end
  local function bank(e)return (e:byte()-65)//9 end
  local function stamp(rows,b)
    local x,y,z=0,0,0
    for _,r in ipairs(rows)do x=x|bits(r.id);y=y|bits(shape(r.file));z=z|bits(norm(r.link_title or r.title)) end
    return string.char(65+b*9+#rows)..string.format('%08x%08x%08x',x,y,z)
  end
  local function name(p,b)return 'ybx-dl-'..p..'-'..b..'.json' end
  local function read(p)
    local e=entry(directory(),p)
    if cached_page==p and cached_key==e then return cached_rows end
    local ok,rows=pcall(function()
      local raw=assert(store:read(name(p,bank(e))));assert(type(raw)=='string' and #raw<=16384)
      assert(check(raw)==e:sub(26));local t=ctx.json:decode(raw);assert(t.schema==1 and t.page==p and type(t.rows)=='table' and #t.rows==count(e))
      for _,r in ipairs(t.rows)do assert(valid(r)) end
      assert(stamp(t.rows,bank(e))==e:sub(1,25));return t.rows
    end)
    if not ok then blocked=true;return nil end
    cached_page,cached_key,cached_rows=p,e,rows;return rows
  end
  local function write(p,b,rows)
    local ok,e=pcall(function()
      assert(#rows<=per)
      for _,r in ipairs(rows)do assert(valid(r)) end
      local raw=ctx.json:encode({schema=1,page=p,rows=rows});assert(type(raw)=='string' and #raw<=16384)
      local file=name(p,b);assert(store:write(file,raw));assert(store:read(file)==raw)
      return stamp(rows,b)..check(raw)
    end)
    if ok then return e end
  end
  function I.save()
    -- Older hosts return zero results; a documented nil,error or thrown error is failure.
    local function success(...)return select('#',...)==0 or (...)==true end
    local ok,v=pcall(function()return success(ctx:save_state())end)
    return ok and v
  end
  local function commit(d,inline,links)
    s.download_pages=d;s.downloads=inline;s.links=links
    if I.save() then cached_page=nil;return true end
    -- A failed ACK is not evidence the save failed. Leave the fully verified
    -- new pointer in memory so an implicit/on-leave save cannot revert a
    -- successful commit. On cold start the durable pointer selects either bank.
    blocked=true;return false
  end
  local function install()
    local rows=s.downloads or {};local d=''
    for p=1,(#rows+per-1)//per do
      if p>maxpages then return false end
      local batch={}
      for i=(p-1)*per+1,math.min(p*per,#rows) do
        local r=rows[i];local nextrow={id=r.id,file=r.file,title=r.title,author=r.author}
        local link=type(s.links)=='table' and s.links[r.file]
        if type(link)=='table' and link.id==r.id and type(s.event_owner)=='string' and #s.event_owner==32 then
          nextrow.launched=s.event_owner
          nextrow.link_title=type(link.title)=='string' and link.title or r.title
          nextrow.link_author=type(link.author)=='string' and link.author or r.author
        end
        batch[#batch+1]=nextrow
      end
      local e=write(p,0,batch);if not e then return false end;d=d..e
    end
    return commit(d,{},nil)
  end
  if directory()~=nil then
    local d=directory()
    if type(d)~='string' or #d%span~=0 or #d>span*maxpages or type(s.downloads)~='table' or #s.downloads~=0 then blocked=true
    else for p=1,#d//span do local e=entry(d,p)
      if not e:match('^[A-R][0-9a-f]+$') then blocked=true;break end
    end end
  elseif s.downloads==nil then s.downloads={}
  elseif type(s.downloads)~='table' then blocked=true
  else
    for _,r in ipairs(s.downloads) do if not valid(r) then blocked=true;break end end
    if not blocked and #s.downloads>per then blocked=not install() end
  end
  function I.owns(other)return other==ctx end
  function I.ready()return not blocked end
  function I.paged()return directory()~=nil end
  function I.total()
    if blocked then return 0 end
    local d=directory();if not d then return #s.downloads end
    local n=0;for p=1,#d//span do n=n+count(entry(d,p)) end;return n
  end
  function I.get(i)
    if blocked then return nil end
    local d=directory();if not d then return s.downloads[i] end
    for p=1,#d//span do local n=count(entry(d,p))
      if i<=n then local rows=read(p);return rows and rows[i] end;i=i-n
    end
  end
  -- Filters are only a negative cache. Always compare the actual row.
  local function visit(key,value,fn)
    if blocked then return nil end
    local d=directory()
    local off=key=='id' and 2 or (key=='file' or key=='path') and 10 or 18
    local mask=bits((key=='file' or key=='path') and shape(value) or value)
    for p=1,d and #d//span or 1 do
      local e=d and entry(d,p)
      if not e or (tonumber(e:sub(off,off+7),16)&mask)==mask then
        local rows=d and read(p) or nil;if d and not rows then return nil end
        for i,r in ipairs(rows or s.downloads) do
          local match
          if key=='title' then match=norm(r.link_title or r.title)==value
          elseif key=='path' then match=shape(r.file)==shape(value)
          else match=r[key]==value end
          if match and fn(r,p,i) then return true end
        end
      end
    end
    return true
  end
  function I.find(key,value)
    local row,page,slot
    visit(key,value,function(r,p,i)row,page,slot=r,p,i;return true end)
    return row,page,slot
  end
  function I.reserved(name,service)
    local taken=false
    visit('path',name,function(r)
      -- ASCII case aliases are exact; Unicode full case tables differ by
      -- device. For the rare missing Unicode row reserve compatible shapes
      -- conservatively; a live row is protected by the real FS stat as well.
      if r.file:lower()==name:lower() then taken=true;return true end
      if r.file:find('[^%z\1-\127]') or name:find('[^%z\1-\127]') then
        local ok,size=pcall(function()return service:size(r.file)end)
        if not ok or type(size)~='number' then taken=true;return true end
      end
    end)
    return taken or blocked
  end
  local function change(p,i,row)
    local d=directory();local e=d and entry(d,p)
    local old
    if not d then old=s.downloads elseif e~='' then old=read(p) else old={} end
    if not old then return false end
    local rows={table.unpack(old)}
    if row then rows[i]=row else table.remove(rows,i) end
    if not d then return commit(nil,rows,s.links) end
    local b=e=='' and 0 or 1-bank(e)
    local new=write(p,b,rows);if not new then return false end
    return commit(d:sub(1,(p-1)*span)..new..d:sub(p*span+1),s.downloads,s.links)
  end
  function I.put(row)
    if blocked or not valid(row)then return false end
    local existing,p,i=I.find('id',row.id);if blocked then return false end
    if existing then return change(p,i,row) end
    if not directory() and #s.downloads>=per and not install() then return false end
    local d=directory();if not d then return change(1,#s.downloads+1,row) end
    for n=1,#d//span do local count_=count(entry(d,n))
      if count_<per then return change(n,count_+1,row) end
    end
    if #d//span>=maxpages then return false end
    return change(#d//span+1,1,row)
  end
  function I.erase(file)
    local r,p,i=I.find('file',file)
    return not blocked and (not r or change(p,i,nil))
  end
  function I.launch(file,owner,record)
    local r,p,i=I.find('file',file);if not r or type(owner)~='string' or #owner~=32 then return false end
    if record and record.id~=r.id then return false end
    local title=record and record.title or r.title
    local author=record and record.author or r.author
    if type(title)~='string' or #title>384 or type(author)~='string' or #author>256 then return false end
    -- Opening from the 64-character download row must not shorten a proven
    -- 96-character catalog launch in this account.
    if r.launched==owner and title==r.title and r.link_title and
        r.link_title:sub(1,#title)==title then title=r.link_title end
    if r.launched==owner and title==r.link_title and author==r.link_author then return true end
    return change(p,i,{id=r.id,file=r.file,title=r.title,author=r.author,launched=owner,
      link_title=title,link_author=author})
  end
  function I.linked(title,author,owner)
    local match,ambiguous
    local ok=visit('title',title,function(r)
      local a=norm(r.link_author or r.author)
      if r.launched==owner and owner~=nil and (not author or a=='' or author==a) then
        if match then ambiguous=true;return true end;match=r.file
      end
    end)
    if ok and not ambiguous then return match end
  end
  return I
end
