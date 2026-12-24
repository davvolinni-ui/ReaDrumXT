-- @noindex
-- Bank parameters are positional. Transfer complete PARMENV blocks by pad
-- identity, including envelope GUIDs, pooled items, shapes and visibility.
local engine=require("ReaDrum.reaper.sampler_engine")
local M={}
local labels={"Gain","Pan","Pitch","Cutoff","Resonance","Drive","Send A","Send B","Decay",
  "Gain (full)","Pan (full)","Transpose","Tune","Gate release","Filter type"}
local keys={volume=1,pan=2,pitch=3,cutoff=4,resonance=5,drive=6,reverb_send=7,delay_send=8,decay=9,
  full_volume=10,full_pan=11,full_pitch=12,tune=13,gate_release=14,filter_type=15}
function M.parameter(index,key)
  local k=keys[key] or key
  local slot=(index-1)%16
  if k>=10 then return 154+slot*6+k-10 end
  -- Parameters 10..57 belong to the original three controls.
  return k<=3 and 10+slot*3+k-1 or 58+slot*6+k-4
end

local function read_bank(r,t,b)
  local fx=engine.find_bank(r,t,b-1)
  if not fx or r.TrackFX_GetNumParams(t,fx)<58 then return end
  local ok,s=r.GetTrackStateChunk(t,"",false)
  assert(ok,"Cannot read sampler bank automation")
  local id=assert(s:find("\nFXID "..r.TrackFX_GetFXGUID(t,fx),1,true))
  local start=assert(s:sub(1,id):match(".*()\nBYPASS "))
  local stop=assert(s:find("\nWAK ",id,true))
  local size=r.TrackFX_GetNumParams(t,fx)
  local a={track=t,fx=fx,raw=s,start=start,stop=stop,aliases={},env={},values={},count=size>=250 and 15 or size>=154 and 9 or 3}
  local body=s:sub(start,stop-1).."\n"
  for line in body:gmatch("[^\n]+") do
    local p=line:match("^PARMALIAS (%d+)")
    if p then a.aliases[tonumber(p)]=line end
  end
  local pos=1
  while true do
    local first,last,p=body:find("\n<PARMENV (%d+)",pos)
    if not first then break end
    local depth=1
    pos=last+1
    while depth>0 do
      local _,nextpos,tag=body:find("\n([<>])",pos)
      assert(nextpos,"Incomplete sampler envelope")
      pos=nextpos+1
      depth=depth+(tag=="<" and 1 or -1)
    end
    a.env[tonumber(p)]=body:sub(first+1,pos-1)
  end
  return a
end

local function alias(pad,i,k,p,old)
  -- Preserve user aliases. The suffix identifies names generated here.
  if old and not old:match(' %[%d%d%d%]"$') then
    return (old:gsub("^PARMALIAS %d+","PARMALIAS "..p))
  end
  local path=type(pad.sample)=="table" and pad.sample.path or pad.sample
  if type(path)~="string" or path=="" then return end
  local name=(path:match("([^/\\]+)$") or path):gsub("%.[^%.]+$",""):gsub('[%c"]'," ")
  return ('PARMALIAS %d "%s - %s [%03d]"'):format(p,name,labels[k],i)
end

local function replace_literal(s,old,new)
  local i,j=s:find(old,1,true)
  assert(i,"Sampler envelope changed during move")
  return s:sub(1,i-1)..new..s:sub(j+1)
end

function M.sync(r,rack,tracks,previous,retiring)
  if not r.GetTrackStateChunk or not r.TrackFX_GetFXGUID then return end
  local banks,old={},{}
  for b,t in pairs(tracks) do banks[b]=read_bank(r,t,b) end
  for b,t in pairs(retiring) do banks[b]=read_bank(r,t,b) end
  for i,id in ipairs(previous or {}) do old[id]=i end
  local updates={}
  for b,t in pairs(tracks) do
    local a=banks[b]
    if a then
      local s=a.raw:sub(a.start,a.stop-1)
      local names,lanes,values={},{},{}
      for slot=1,16 do
        local i=(b-1)*16+slot
        local pad=rack.pads[i]
        local from=old[pad.id] or i
        local source=banks[(from-1)//16+1]
        for k=1,a.count do
          local p,q=M.parameter(i,k),M.parameter(from,k)
          local name=alias(pad,i,k,p,source and source.aliases[q])
          if name~=a.aliases[p] then
            if a.aliases[p] then s=replace_literal(s,"\n"..a.aliases[p],"") end
            if name then names[#names+1]=name end
          end
          if from~=i then
            local lane=source and source.env[q]
            if a.env[p] then s=replace_literal(s,"\n"..a.env[p],"") end
            if lane then
              lanes[#lanes+1]=lane:gsub("^<PARMENV %d+","<PARMENV "..p):gsub('^([^\n]-) "[^\n]*"\n','%1\n')
              if lane:find("\nVIS 1 ") then a.reveal=true end
            end
            values[p]=source and source.count>=k and r.TrackFX_GetParam(source.track,source.fx,q) or (k==1 and 100 or 0)
          end
        end
      end
      if #names>0 then s=replace_literal(s,"\nFXID ","\n"..table.concat(names,"\n").."\nFXID ") end
      if #lanes>0 then s=s.."\n"..table.concat(lanes,"\n") end
      a.new=a.raw:sub(1,a.start-1)..s..a.raw:sub(a.stop)
      a.values=values
      if a.new~=a.raw or next(values) then updates[#updates+1]=a end
    end
  end
  -- Snapshot every source before writing any destination, including swaps.
  local written={}
  local ok,err=pcall(function()
    for _,a in ipairs(updates) do
      written[#written+1]=a
      if a.new~=a.raw then assert(r.SetTrackStateChunk(a.track,a.new,false),"Cannot update sampler lanes") end
      for p,v in pairs(a.values) do
        if not r.GetFXEnvelope(a.track,a.fx,p,false) then r.TrackFX_SetParam(a.track,a.fx,p,v) end
      end
      if a.reveal then r.SetMediaTrackInfo_Value(a.track,"B_SHOWINTCP",1) end
    end
  end)
  if not ok then
    for _,a in ipairs(written) do r.SetTrackStateChunk(a.track,a.raw,false) end
    error(err)
  end
  if #updates>0 then r.TrackList_AdjustWindows(false);r.UpdateArrange() end
end
return M
