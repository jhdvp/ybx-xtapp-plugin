-- Private SD index. The active bank and small membership filters are committed with
-- app state. A partial write to the inactive bank cannot replace a live page.
-- The old inline format is still used for small libraries. EPUBs never move.
function F.mount_downloads(ctx, valid_file)
  local s,store=ctx.state,ctx.storage
  local I={};local per,span,maxpages=8,41,240 -- two private files per page; host quota is 512 files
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
  local function fingerprint(raw)
    -- Hex bit pattern stays an integer on both 32- and 64-bit Lua.
    -- Decimal 2166136261 becomes a float on signed 32-bit builds.
    local h=0x811c9dc5
    for i=1,#raw do h=((h~raw:byte(i))*16777619)&0xffffffff end
    return h
  end
  local function check(raw)return string.format('%08x',fingerprint(raw)) end
  local alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  local function token(id)
    local h=fingerprint(id);h=h~(h>>16)
    local a,b=(h&63)+1,((h>>6)&63)+1
    return alphabet:sub(a,a)..alphabet:sub(b,b)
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
    local ids,y,z={},0,0
    for _,r in ipairs(rows)do ids[#ids+1]=token(r.id);y=y|bits(shape(r.file));z=z|bits(norm(r.link_title or r.title)) end
    return string.char(65+b*9+#rows)..table.concat(ids)..string.rep('..',per-#rows)..string.format('%08x%08x',y,z)
  end
  local function name(p,b)return 'ybx-dl-'..p..'-'..b..'.json' end
  local function read(p)
    local e=entry(directory(),p)
    if cached_page==p and cached_key==e then return cached_rows end
    local ok,rows=pcall(function()
      local file=name(p,bank(e))
      if store.size then local size=assert(store:size(file));assert(type(size)=='number' and size<=16384 and size>0) end
      local raw=assert(store:read(file));assert(type(raw)=='string' and #raw<=16384)
      assert(check(raw)==e:sub(34));local t=ctx.json:decode(raw);assert(t.schema==1 and t.page==p and type(t.rows)=='table' and #t.rows==count(e))
      for _,r in ipairs(t.rows)do assert(valid(r)) end
      assert(stamp(t.rows,bank(e))==e:sub(1,33));return t.rows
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
  -- Only used for a page not referenced by the durable directory. Reserve
  -- BOTH filenames before publishing: the SDK's shared 512-file limit must not
  -- permit an append today but prevent that same book from being deleted later.
  local function discard_unpublished(p)
    for b=0,1 do pcall(function()store:remove(name(p,b))end) end
  end
  local function first_write(p,rows)
    local e=write(p,1,{}) and write(p,0,rows)
    if not e then discard_unpublished(p) end
    return e
  end
  function I.save()
    -- Older hosts return zero results; a documented nil,error or thrown error is failure.
    local function success(...)return select('#',...)==0 or (...)==true,select(2,...) end
    local ok,v,why=pcall(function()return success(ctx:save_state())end)
    return ok and v,ok and why or nil
  end
  local function commit(d,inline,links)
    local old,hash,items,owners=s.download_pages,s.download_pages_check,s.downloads,s.links
    s.download_pages=d;s.download_pages_check=d and check(d) or nil;s.downloads=inline;s.links=links
    local ok,why=I.save()
    if ok then cached_page=nil;return true end
    -- These SDK §28 validation/resource results precede any durable write.
    -- Keep the committed collection usable even if app state is full.
    if why=='limit_exceeded' or why=='out_of_memory' or why=='invalid_argument' then
      s.download_pages,s.download_pages_check,s.downloads,s.links=old,hash,items,owners
      return false
    end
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
      local e=first_write(p,batch)
      if not e then
        for old=1,p-1 do discard_unpublished(old) end
        return false
      end
      d=d..e
    end
    if commit(d,{},nil) then return true end
    if not blocked then for p=1,#d//span do discard_unpublished(p) end end
    return false
  end
  if directory()~=nil then
    local d=directory()
    if type(d)~='string' or #d%span~=0 or #d>span*maxpages or s.download_pages_check~=check(d) or type(s.downloads)~='table' or #s.downloads~=0 then blocked=true
    else for p=1,#d//span do local e=entry(d,p)
      if not e:sub(1,1):match('^[A-R]$') or not e:sub(18):match('^[0-9a-f]+$') or
          e:sub(2,1+2*count(e)):find('[^%w+/]') or e:sub(2+2*count(e),17)~=string.rep('..',per-count(e)) then blocked=true;break end
    end end
  elseif s.downloads==nil then s.downloads={}
  elseif type(s.downloads)~='table' then blocked=true
  else
    for _,r in ipairs(s.downloads) do if not valid(r) then blocked=true;break end end
    -- A failed pre-publication migration (full/readonly card) leaves the
    -- old inline index authoritative, including its original reader links.
    -- Users can still browse/open/remove those books. A *lost state-save
    -- acknowledgment*, unlike a page-write failure, is fenced inside commit.
    if not blocked and #s.downloads>per then install() end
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
    local path=key=='file' or key=='path'
    local off=path and 18 or 26;local hint=path and shape(value) or value
    local mask,tag=key~='id' and bits(hint),key=='id' and token(value)
    for p=1,d and #d//span or 1 do
      local e=d and entry(d,p)
      local possible=not e
      if e and tag then
        for offset=2,2*count(e),2 do if e:sub(offset,offset+1)==tag then possible=true;break end end
      elseif e then possible=(tonumber(e:sub(off,off+7),16)&mask)==mask end
      if possible then
        local rows=d and read(p) or nil;if d and not rows then return nil end
        for i,r in ipairs(rows or s.downloads) do
          local match
          if key=='title' then match=norm(r.link_title or r.title)==value
          elseif key=='path' then match=shape(r.file)==hint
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
  -- A failed stat is not proof of absence. A later verified duplicate may
  -- still answer a catalogue lookup; otherwise keep the unknown result.
  local function file_state(service,file)
    local ok,size,err=pcall(function()return service:size(file)end)
    if not ok then return nil,'unavailable' end
    if size==nil and (err==nil or err=='not_found') then return nil end
    if err~=nil then return nil,'unavailable' end
    if type(size)=='number' and size>=0 and size<math.huge and size==math.floor(size) then
      if size>4 then return file end
      return nil -- verified incomplete file; existing repair behavior
    end
    return nil,'unavailable'
  end
  function I.existing(id,service,preferred)
    -- Historical installs can contain a missing old filename followed by a
    -- successfully re-downloaded row of the same ID. Don't stop at the stale row.
    local file,unknown
    if blocked then return nil,'unavailable' end
    if preferred and cached_page and directory() and cached_key==entry(directory(),cached_page) then
      for _,r in ipairs(cached_rows)do if r.file==preferred and r.id==id then
        return file_state(service,preferred)
      end end
    end
    local visited=visit(preferred and 'file' or 'id',preferred or id,function(r)
      if r.id~=id then return false end
      local found,reason=file_state(service,r.file)
      if found then file=found;return true end
      if reason then unknown=true end
    end)
    if file then return file end
    if not visited or unknown then return nil,'unavailable' end
    return nil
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
    local new
    if e=='' then new=first_write(p,rows) else new=write(p,b,rows) end
    if not new then return false end
    local ok=commit(d:sub(1,(p-1)*span)..new..d:sub(p*span+1),s.downloads,s.links)
    if not ok and not blocked and e=='' then discard_unpublished(p) end
    return ok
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
