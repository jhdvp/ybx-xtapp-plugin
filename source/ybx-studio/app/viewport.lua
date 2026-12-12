-- §3 and §6: portrait g:size() and pointer coordinates are physical pixels.
-- Only the two verified geometry profiles opt in. The original 480x800 hosts
-- keep their unmodified graphics handle, exact font metrics and input boxes.
local V={}
local neo={n=24,d=25,ox=45,oy=0}     -- 461x768 inside 552x768
local x6 ={n=32,d=25,ox=72,oy=0}     -- 614x1024 inside 758x1024
function V.profile(ctx,g)
  local w,h
  if g.size then w,h=g:size() end
  if type(w)~='number' or type(h)~='number' then
    local s=ctx and ctx.screen
    if s then w,h=s.width,s.height end
  end
  if w==552 and h==768 then return neo end
  if w==758 and h==1024 then return x6 end
end
local function px(p,v) return math.floor(v*p.n/p.d+.5) end
V.px=px
function V.box(p,x,y,w,h)
  local a,b=px(p,x),px(p,y)
  return p.ox+a,p.oy+b,px(p,x+w)-a,px(p,y+h)-b
end
local G={}
G.__index=G
function G:clear(...) return self.raw:clear(...) end
function G:line(x,y,a,b,...)
  local p=self.p
  return self.raw:line(p.ox+px(p,x),p.oy+px(p,y),p.ox+px(p,a),p.oy+px(p,b),...)
end
function G:rect(x,y,w,h,opts)
  x,y,w,h=V.box(self.p,x,y,w,h)
  if w>0 and h>0 then return self.raw:rect(x,y,w,h,opts) end
end
function G:fill_rect(x,y,w,h)
  x,y,w,h=V.box(self.p,x,y,w,h)
  if w<=0 or h<=0 then return end
  -- fill_rect is not a required API. The portable §6 form is rect(...,{fill=true}).
  return self.raw:rect(x,y,w,h,{fill=true})
end
function G:text(x,y,s,opts)
  local p=self.p
  return self.raw:text(p.ox+px(p,x),p.oy+px(p,y),s,opts)
end
function G:image(img,x,y,opts)
  -- All foreground callers supply a destination size; keep source assets
  -- immutable. Standard nearest-neighbour destination sizing needs no rotation.
  local p=self.p
  return self.raw:image(img,p.ox+px(p,x),p.oy+px(p,y),{w=px(p,opts.w),h=px(p,opts.h),invert=opts.invert})
end
function V.graphics(p,g)
  return p and setmetatable({p=p,raw=g},G) or g
end
return V
