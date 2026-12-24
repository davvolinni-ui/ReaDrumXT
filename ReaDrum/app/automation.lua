-- @noindex
local engine=require("ReaDrum.reaper.sampler_engine")
local parameter=require("ReaDrum.reaper.bank_automation").parameter
local sends={reverb_send="aux_a",delay_send="aux_b"}
local M={}

local function track_action(r,track,command)
  local selected={}
  for i=0,r.CountSelectedTracks2(0,true)-1 do selected[#selected+1]=r.GetSelectedTrack2(0,i,true) end
  r.SetOnlyTrackSelected(track)
  r.Main_OnCommand(command,0)
  r.SetTrackSelected(track,false)
  for _,tr in ipairs(selected) do r.SetTrackSelected(tr,true) end
end

local function placeholder(r,env)
  if not env or r.CountEnvelopePoints(env)>0 or r.CountAutomationItems(env)>0 then return false end
  local ok,s=r.GetEnvelopeStateChunk(env,"",false)
  return ok and s:find("\nACT 0") and s:find("\nVIS 0")
end

local function track_lane(r,track,pan)
  local key=pan and "<PANENV2" or "<VOLENV2"
  local env=r.GetTrackEnvelopeByChunkName(track,key)
  if env and not placeholder(r,env) then return env end
  -- REAPER's native show actions initialize the envelope at the track value.
  track_action(r,track,pan and 40407 or 40406)
  return r.GetTrackEnvelopeByChunkName(track,key)
end

local function visible_chunk(r,env)
  if not env then return end
  local ok,s=r.GetEnvelopeStateChunk(env,"",false)
  if ok and s:find("\nVIS 1 ",1,true) then return s end
end

local function hide_lane(r,env,s)
  return r.SetEnvelopeStateChunk(env,(s:gsub("\nVIS 1 ","\nVIS 0 ",1)),false)
end

local function reveal_lane(r,track,env)
  local ok,chunk=r.GetEnvelopeStateChunk(env,"",false)
  if ok then
    local visible=chunk:gsub("\nVIS %d+ %d+","\nVIS 1 1",1)
    if visible~=chunk then r.SetEnvelopeStateChunk(env,visible,false) end
  end
  r.SetMediaTrackInfo_Value(track,"B_SHOWINTCP",1)
  local parent=r.GetParentTrack(track)
  while parent do
    r.SetMediaTrackInfo_Value(parent,"I_FOLDERCOMPACT",0)
    parent=r.GetParentTrack(parent)
  end
  r.TrackList_AdjustWindows(false)
end

-- Append-only sampler layout. Never reinterpret a saved multiplier or offset.
local wide={volume="full_volume",pan="full_pan",pitch="full_pitch"}
local function resolve(r,t,fx,index,key)
  local count=r.TrackFX_GetNumParams(t,fx)
  local mapped=count>=250 and wide[key] or key
  if count<250 and key=="tune" then mapped="pitch" end
  local p=parameter(index,mapped)
  if count<(p>=154 and 250 or p>=58 and 154 or 58) then return end
  local legacy=mapped~=key and wide[key] and parameter(index,key) or nil
  return p,legacy
end

-- An output also has a separate pad wet feed to the same destination.
-- Only automate the tagged output send, never the first matching route.
local function output_send(app,track,key,create)
  local r=app.host
  if create then app:ensure_aux_track(key) end
  local dst=app:aux_track(key)
  if not dst then return end
  for i=0,app.adapter:send_count(track)-1 do
    if app.adapter:send_destination(track,i)==dst and app.adapter:get_send_value(track,i,"I_SRCCHAN")==0 then
      local tag=require("ReaDrum.reaper.tags").read_send(app.adapter,track,i)
      if tag and tag.rack_id==app.rack.id and tag.object_id:find("/output-aux-",1,true) then
        local env=r.GetTrackSendInfo_Value(track,0,i,"P_ENV:<VOLENV")
        if env and placeholder(r,env) then
          if not create then return i end
          local ok,s=r.GetEnvelopeStateChunk(env,"",false)
          if not ok then return i end
          local base=app.adapter:get_send_value(track,i,"D_VOL")
          s=s:gsub("\nACT 0","\nACT 1",1):gsub("\nARM 0","\nARM 1",1):gsub("\nVIS 0","\nVIS 1",1)
          s=s:gsub("\n>",("\nPT 0 %.17g 0\n>"):format(base),1)
          if not r.SetEnvelopeStateChunk(env,s,false) then return i end
          env=r.GetTrackSendInfo_Value(track,0,i,"P_ENV:<VOLENV")
          r.TrackList_AdjustWindows(false)
        end
        return i,env
      end
    end
  end
end

local function set_lane(app,key,index,track,toggle)
  local r=app.host
  local env
  if index then
    if sends[key] then app:ensure_aux_track(sends[key]) end
    local n=app:pad(index).logical_index-1
    local bank=math.floor(n/16)
    track=app:find_track("bank",tostring(bank))
    local fx=track and engine.find_bank(r,track,bank)
    if fx then
      local param,legacy=resolve(r,track,fx,n+1,key)
      if param then
        env=r.GetFXEnvelope(track,fx,param,false)
        if not env and legacy then env=r.GetFXEnvelope(track,fx,legacy,false) end
        if not env then toggle=false;env=r.GetFXEnvelope(track,fx,param,true) end
      end
    end
  elseif track and (key=="aux_a" or key=="aux_b") then
    local _,existing=output_send(app,track,key,false)
    if not existing then toggle=false end
    env=existing or select(2,output_send(app,track,key,true))
  elseif track then
    env=r.GetTrackEnvelopeByChunkName(track,key=="pan" and "<PANENV2" or "<VOLENV2")
    if not env or placeholder(r,env) then toggle=false;env=track_lane(r,track,key=="pan") end
  end
  if not env then
    r.ShowMessageBox("No matching automation lane was found. Check that the rack and current sampler bank are loaded.","ReaDrumXT",0)
    return false
  end
  local s=toggle and r.GetMediaTrackInfo_Value(track,"B_SHOWINTCP")>0 and visible_chunk(r,env)
  if s then
    if not hide_lane(r,env,s) then return false end
    if index then
      local any=false
      for i=0,r.CountTrackEnvelopes(track)-1 do
        if visible_chunk(r,r.GetTrackEnvelope(track,i)) then any=true;break end
      end
      if not any then r.SetMediaTrackInfo_Value(track,"B_SHOWINTCP",0) end
    end
    r.TrackList_AdjustWindows(false)
    r.UpdateArrange()
    return true
  end
  reveal_lane(r,track,env)
  track_action(r,track,40913) -- Vertical scroll selected tracks into view
  r.SetCursorContext(2,env)
  r.UpdateArrange()
  return true
end

function M.show(app,key,index,track) return set_lane(app,key,index,track,false) end
function M.toggle(app,key,index,track) return set_lane(app,key,index,track,true) end

-- The pad parameters are gain multipliers and pan/pitch offsets. Never
-- transfer their playback values into the rack's saved controls.
local function clamp(x,lo,hi)return math.min(hi,math.max(lo,x)) end
local function mode(r,t)
  local override=r.GetGlobalAutomationOverride and r.GetGlobalAutomationOverride() or -1
  return override>=0 and override or r.GetTrackAutomationMode(t)
end

-- Match the stored precision of REAPER's Record envelope automation entry.
-- Round-trip only the just-recorded lane after transport stop, including
-- when the mouse is still held. Do not create an extra undo entry.
local function finish_fx(ui,g)
  local r=g.r
  r.TrackFX_EndParamEdit(g.track,g.fx,g.param)
  if not g.latch or r.GetPlayState()~=0 or r.EnumProjects(-1,"")~=g.project
      or not g.env or r.GetFXEnvelope(g.track,g.fx,g.param,false)~=g.env then return end
  if g.anchor then
    ui.latch_checks=ui.latch_checks or {}
    g.check_at=r.time_precise()+.15
    ui.latch_checks[g]=true
  end
  local ok,chunk=r.GetEnvelopeStateChunk(g.env,"",false)
  if ok and chunk:match(">%s*$") then r.SetEnvelopeStateChunk(g.env,chunk,false) end
end

function M.finish(ui)
  local g=ui.automation_gesture
  if not g then return end
  ui.automation_gesture=nil
  local r=g.r
  if not r.ValidatePtr(g.track,"MediaTrack*") then return end
  if g.fx and g.latch and (r.GetPlayState()&3)==1 and mode(r,g.track)==4 then
    ui.latched_fx=ui.latched_fx or {}
    ui.latched_fx[g.guid..":"..g.param]=g
    return
  end
  if g.fx then finish_fx(ui,g)
  elseif g.send then r.SetTrackSendUIVol(g.track,g.send,g.last,1)
  elseif g.key=="volume" then r.SetTrackUIVolume(g.track,g.last,false,true,3)
  else r.SetTrackUIPan(g.track,g.last,false,true,3) end
end

-- REAPER otherwise commits an intermediate FX edit before it commits the
-- recorded envelope. Keep the last knob value active through the latch tail.
function M.poll(ui,closing)
  -- Pending FX writes can land at the returned edit cursor after stop.
  if ui.latch_checks then
    for g in pairs(ui.latch_checks) do
      local r=g.r
      if closing or r.GetPlayState()~=0 or r.EnumProjects(-1,"")~=g.project then
        ui.latch_checks[g]=nil
      elseif r.time_precise()>=g.check_at then
        ui.latch_checks[g]=nil
        if r.ValidatePtr(g.track,"MediaTrack*") and r.GetFXEnvelope(g.track,g.fx,g.param,false)==g.env then
          local valid,t,v=r.GetEnvelopePoint(g.env,0)
          if valid and t==0 and math.abs(v-g.last)<.00011 and v~=g.anchor then
            r.SetEnvelopePoint(g.env,0,nil,g.anchor,nil,nil,nil,true)
          end
        end
      end
    end
    if not next(ui.latch_checks) then ui.latch_checks=nil end
  end
  if not ui.latched_fx then return end
  for key,g in pairs(ui.latched_fx) do
    local r=g.r
    if not r.ValidatePtr(g.track,"MediaTrack*") or r.TrackFX_GetFXGUID(g.track,g.fx)~=g.guid then
      ui.latched_fx[key]=nil
    elseif closing or r.EnumProjects(-1,"")~=g.project or (r.GetPlayState()&3)~=1
        or mode(r,g.track)~=4 or r.GetFXEnvelope(g.track,g.fx,g.param,false)~=g.env
        or not select(2,r.GetEnvelopeStateChunk(g.env,"",false)):find("\nARM 1") then
      ui.latched_fx[key]=nil
      finish_fx(ui,g)
    else
      r.TrackFX_SetParam(g.track,g.fx,g.param,g.last)
    end
  end
  if not next(ui.latched_fx) then ui.latched_fx=nil end
end

function M.control(ui,id,key,index,track,base,scale)
  local app=ui.app
  local r=app.host
  if not key or not r or not r.GetPlayState then return nil,base end
  local fx,param,legacy
  if index then
    local n=app:pad(index).logical_index-1
    local b=n//16
    track=app:find_track("bank",tostring(b))
    if not track then return nil,base end
    fx=engine.find_bank(r,track,b)
    if not fx then return nil,base end
    param,legacy=resolve(r,track,fx,n+1,key)
    if not param then return nil,base end
  end
  if not track then return nil,base end
  local env,send
  local output=key=="aux_a" or key=="aux_b"
  if output then send,env=output_send(app,track,key,false)
  elseif fx then env=r.GetFXEnvelope(track,fx,param,false)
  else env=r.GetTrackEnvelopeByChunkName(track,key=="pan" and "<PANENV2" or "<VOLENV2") end
  if not fx and placeholder(r,env) then env=nil end
  -- Report lane presence independently of playback, visibility and write mode.
  local indicator=env or (legacy and r.GetFXEnvelope(track,fx,legacy,false))
  if (r.GetPlayState()&3)~=1 then return nil,base,indicator end
  local m=mode(r,track)
  local write=m==2 or m==3 or m==4
  if not write and not indicator then return nil,base end
  local g={r=r,id=id,key=key,track=track,fx=fx,param=param,base=base,scale=scale or 1,env=env,write=write,latch=m==4}
  local shown=base
  if output then
    g.output=true;g.send=send
    if env then
      local _,vol=r.GetTrackSendUIVolPan(track,send)
      shown=vol
    end
  elseif fx then
    local v=r.TrackFX_GetParam(track,fx,param)
    if param>=154 then
      if legacy then
        local old=r.TrackFX_GetParam(track,fx,legacy)
        if key=="volume" then base=base*math.sqrt(math.max(0,old)/100)
        elseif key=="pan" then base=base+old/200
        else base=base+old*g.scale end
      end
      g.base=base
      g.unit=key=="pan" and .005 or key=="pitch" and g.scale or
        (key=="tune" or key=="filter_type") and 1 or .01
      shown=base+v*g.unit
      if key=="volume" or key=="pan" or key=="gate_release" then shown=clamp(shown,0,1) end
    elseif param>=58 then shown=clamp(base+v/100,0,1)
    elseif key=="volume" then shown=clamp(base*math.sqrt(math.max(0,v)/100),0,1)
    elseif key=="pan" then shown=clamp(base+v/200,0,1)
    else shown=base+v*g.scale end
  elseif env then
    local _,vol,pan=r.GetTrackUIVolPan(track)
    shown=key=="volume" and vol*g.scale or (pan+1)/2
  end
  return g,shown,indicator
end

function M.indicator(ui,env)
  if not env then return end
  local r,c=ui.host,ui.ctx
  local x=r.ImGui_GetItemRectMax(c)-4
  local _,top=r.ImGui_GetItemRectMin(c)
  local draw=r.ImGui_GetWindowDrawList(c)
  r.ImGui_DrawList_AddCircleFilled(draw,x,top+4,3.5,0x10171EFF)
  r.ImGui_DrawList_AddCircleFilled(draw,x,top+4,2.5,0x54E5D1FF)
end

-- The pad controls have a wider range than the sampler's relative automation
-- parameters. Keep the drag preview within the same limits as the write.
function M.reachable(g,value)
  if not g or not g.write or not g.fx or g.param>=58 then return value end
  if g.key=="volume" then return math.min(value,g.base*math.sqrt(2)) end
  local span=g.key=="pan" and .5 or 24*g.scale
  return clamp(value,g.base-span,g.base+span)
end

function M.edit(ui,g,changed,value,held)
  if not g then return changed end
  local old=ui.automation_gesture
  local same=old and old.id==g.id and old.track==g.track and old.param==g.param
  if same and (not held or not g.write) then M.finish(ui);same=false end
  if not g.write then return false end
  if not changed and not (held and same) then return false end
  if not same and ui.automation_gesture then M.finish(ui) end
  local r=g.r
  if not same and sends[g.key] then ui.app:ensure_aux_track(sends[g.key]) end
  if not g.env then
    if g.output then g.send,g.env=output_send(ui.app,g.track,g.key,true)
    elseif g.fx then g.env=r.GetFXEnvelope(g.track,g.fx,g.param,true)
    else g.env=track_lane(r,g.track,g.key=="pan") end
    if not g.env then ui.app.status="Automation lane unavailable";return false end
  end
  if not same then
    local ok,s=r.GetEnvelopeStateChunk(g.env,"",false)
    if not ok or s:find("\nARM 0") or s:find("\nACT 0") then
      ui.app.status="Enable and arm this envelope in REAPER to record"
      return false
    end
    -- A bank starts hidden even when its envelope has VIS 1. Reveal it
    -- without changing the selected track or moving focus off the mixer.
    if (g.fx or g.output) and (r.GetMediaTrackInfo_Value(g.track,"B_SHOWINTCP")==0 or not s:find("\nVIS 1 1")) then
      reveal_lane(r,g.track,g.env)
      r.UpdateArrange()
    end
  end
  local v=value
  if g.fx then
    if g.unit then v=(value-g.base)/g.unit
    elseif g.param>=58 then v=clamp((value-g.base)*100,-100,100)
    elseif g.key=="volume" then
      if g.base==0 then ui.app.status="Raise the pad gain above zero before recording";return false end
      v=clamp(100*(value/g.base)^2,0,200)
    elseif g.key=="pan" then v=clamp((value-g.base)*200,-100,100)
    else v=clamp((value-g.base)/g.scale,-24,24) end
    if g.latch then
      g.guid=r.TrackFX_GetFXGUID(g.track,g.fx)
      g.project=r.EnumProjects(-1,"")
      local key=g.guid..":"..g.param
      local prior=same and old or (ui.latched_fx and ui.latched_fx[key])
      if prior then
        g.anchor=prior.anchor
      elseif r.GetPlayPosition()>.1 then
        local valid,t,v=r.GetEnvelopePoint(g.env,0)
        if valid and t==0 then g.anchor=v end
      end
      if ui.latched_fx then ui.latched_fx[key]=nil end
    end
    r.TrackFX_SetParam(g.track,g.fx,g.param,v)
  elseif g.output then
    r.SetTrackSendUIVol(g.track,g.send,v,0)
  elseif g.key=="volume" then
    v=value/g.scale;r.SetTrackUIVolume(g.track,v,false,false,3)
  else v=value*2-1;r.SetTrackUIPan(g.track,v,false,false,3) end
  g.last=v;ui.automation_gesture=g
  if not held then M.finish(ui) end
  return false
end

local modes={"Trim/Read","Read","Touch","Write","Latch","Latch Preview"}
local colors={[1]=0x66D49AFF,[2]=0xFFB247FF,[3]=0xFF514BFF,[4]=0xC296FFFF,[5]=0xC296FFFF}

local function mode_menu(ui,t)
  local r,c=ui.host,ui.ctx
  local current=mode(r,t)
  if r.GetGlobalAutomationOverride()>=0 then
    r.ImGui_TextDisabled(c,"REAPER override: "..(modes[current+1] or "Active"))
    return
  end
  for i=1,5 do
    if r.ImGui_MenuItem(c,modes[i],"",current==i-1) then
      M.finish(ui)
      r.SetTrackAutomationMode(t,i-1)
    end
    if i==3 then ui:tooltip("During playback, drag a control to record. Release to stop.")
    elseif i==4 then ui:tooltip("Write continuously replaces all armed envelopes on this track during playback.")
    elseif i==5 then ui:tooltip("Recording continues after release until playback stops.") end
  end
end

local function bank_lanes(ui,t,bank)
  local r,c=ui.host,ui.ctx
  local fx=engine.find_bank(r,t,bank-1)
  if not fx then return end
  local lanes={}
  local count=r.TrackFX_GetNumParams(t,fx)
  for p=10,(count>=250 and 249 or count>=154 and 153 or 57) do
    local env=r.GetFXEnvelope(t,fx,p,false)
    if env then lanes[#lanes+1]=env end
  end
  r.ImGui_Separator(c)
  if #lanes==0 then r.ImGui_TextDisabled(c,"No pad envelopes yet");return end
  local visible=false
  if r.GetMediaTrackInfo_Value(t,"B_SHOWINTCP")>0 then
    for _,env in ipairs(lanes) do
      if visible_chunk(r,env) then visible=true;break end
    end
  end
  if not r.ImGui_MenuItem(c,visible and "Hide envelopes" or "Show envelopes") then return end
  if not visible then
    for _,env in ipairs(lanes) do reveal_lane(r,t,env) end
    track_action(r,t,40913)
    r.UpdateArrange()
  else
    for _,env in ipairs(lanes) do
      local s=visible_chunk(r,env)
      if s then hide_lane(r,env,s) end
    end
    r.SetMediaTrackInfo_Value(t,"B_SHOWINTCP",0)
    r.TrackList_AdjustWindows(false)
    r.UpdateArrange()
  end
end

function M.bank_menu(ui,bank)
  local app,r,c=ui.app,ui.host,ui.ctx
  local t=app:find_track("bank",tostring(bank-1))
  local current=t and mode(r,t)
  local color=colors[current]
  if color then
    local x,y=r.ImGui_GetItemRectMax(c)
    local draw=r.ImGui_GetWindowDrawList(c)
    r.ImGui_DrawList_AddCircleFilled(draw,x-6,y-6,4,0x17191DFF)
    r.ImGui_DrawList_AddCircleFilled(draw,x-6,y-6,3,color)
  end
  local title="Bank "..string.char(64+bank)
  ui:tooltip(title..(current and (" · "..(modes[current+1] or "Override")) or "").."\nRight-click for automation")
  if not r.ImGui_BeginPopupContextItem(c,"##bank_auto"..bank) then return end
  r.ImGui_TextDisabled(c,title.." automation")
  if t then
    mode_menu(ui,t)
    bank_lanes(ui,t,bank)
  else
    r.ImGui_TextDisabled(c,"Load a sample in this bank first")
  end
  r.ImGui_EndPopup(c)
end
return M
