-- @noindex
-- Pad waveform editor. Edits are applied to the existing sampler controls.
local bank=require("ReaDrum.reaper.sampler_bank")
local M={}
local function clamp(x,a,b) return math.max(a,math.min(b,x)) end
local function name(i) return string.char(65+(i-1)//16)..string.format("%02d",(i-1)%16+1) end
local function set_preview_loop(ui,index,enabled)
  local pad=ui.app:pad(index)
  local logical=((pad and pad.logical_index) or index)-1
  bank.preview_loop(ui.host,logical//16,logical%16,enabled,ui.app.rack.engine_namespace or 0)
end

function M.stop(ui)
  local s=ui.sampler
  if s then
    if s.preview_pad then
      set_preview_loop(ui,s.preview_pad,false)
      ui.app:release_pad_audition(s.preview_pad);s.preview_pad=nil
    end
    if s.pad_preview then ui.app:release_pad_audition(s.pad);s.pad_preview=nil end
    if s.preview then pcall(ui.host.CF_Preview_Stop,s.preview) end
    s.preview=nil
    s.drag=nil
    s.moved=nil
  end
end

function M.toggle(ui)
  M.stop(ui)
  if ui.main_view=="sampler" then
    ui.main_view="sequencer"
  else
    ui.main_view="sampler"
  end
end

function M.source(ui)
  M.stop(ui)
  local pad=ui.app:pad()
  local c=pad.default_controls or {}
  local path=type(pad.sample)=="table" and pad.sample.path or pad.sample
  local s={path=path or nil,pad=ui.app.selected_pad,rack=ui.app.rack,
    original={c.sample_start or 0,c.sample_end or 1},
    bounds={c.sample_start or 0,c.sample_end or 1},
  }
  ui.sampler=s
  return s
end

function M.overview(ui,w,C)
  local r,c,s=ui.host,ui.ctx,ui.sampler
  local v=ui.waveform_views and ui.waveform_views["##large_pad_waveform"]
  local x,y=r.ImGui_GetCursorScreenPos(c)
  local d=r.ImGui_GetWindowDrawList(c)
  local h=30
  r.ImGui_InvisibleButton(c,"##edit_overview",w,h)
  local hovered=r.ImGui_IsItemHovered(c)
  if hovered and r.ImGui_SetItemUsingMouseWheel then r.ImGui_SetItemUsingMouseWheel(c) end
  local wheel=hovered and r.ImGui_GetMouseWheel(c) or 0
  if v and wheel~=0 then
    local mx=r.ImGui_GetMousePos(c)
    v.first,v.last=require("ReaDrum.core.waveform_view").zoom(v.first,v.last,math.max(0,math.min(1,(mx-x)/w)),wheel)
    ui.control_wheel_consumed=true;ui.sequence_wheel_consumed=true
  end
  if v and r.ImGui_IsItemActive(c) then
    local span=v.last-v.first
    local mx=r.ImGui_GetMousePos(c)
    v.first=clamp((mx-x)/w-span/2,0,1-span);v.last=v.first+span
  elseif v and r.ImGui_IsItemClicked(c,1) then v.first,v.last=0,1 end
  r.ImGui_DrawList_AddRectFilled(d,x,y,x+w,y+h,C.panel2,3)
  if s.points and #s.points>0 and s.points.range then
    local range=s.points.range
    local top,bottom
    for i=0,math.floor(w)-1 do
      local first=math.floor(i*#s.points/w)+1
      local last=math.max(first,math.floor((i+1)*#s.points/w))
      local lo,hi=0,0
      for k=first,math.min(#s.points,last) do
        lo=math.min(lo,range.lo[k] or 0);hi=math.max(hi,range.hi[k] or 0)
      end
      local nt=y+h/2-math.min(1,hi)*12
      local nb=y+h/2-math.max(-1,lo)*12
      if top then r.ImGui_DrawList_AddQuadFilled(d,x+i-1,top,x+i,nt,x+i,nb,x+i-1,bottom,C.muted) end
      top,bottom=nt,nb
    end
  end
  local ctrl=ui.app:pad().default_controls
  local a,b=ctrl.sample_start or 0,ctrl.sample_end or 1
  r.ImGui_DrawList_AddRectFilled(d,x+w*a,y,x+w*b,y+h,(C.accent&0xffffff00)|35)
  if v then
    r.ImGui_DrawList_AddRectFilled(d,x+w*v.first,y,x+w*v.last,y+h,(C.accent&0xffffff00)|30)
    r.ImGui_DrawList_AddRect(d,x+w*v.first,y,x+w*v.last,y+h,C.text,3)
  end
  if s.playhead then
    local ph=x+w*s.playhead
    r.ImGui_DrawList_AddLine(d,ph,y,ph,y+h,C.playhead,2)
  end
  ui:tooltip("Sample overview\nClick or drag to pan, wheel to zoom, right-click to fit")
end

function M.update_playhead(ui,s)
  local app,r=ui.app,ui.host
  local logical=app.selected_pad-1
  local position,beat=bank.playhead(r,logical//16,logical%16,app.rack.engine_namespace or 0)
  local now=r.time_precise()
  if beat~=s.last_beat then s.last_beat=beat;s.beat_time=now end
  s.playhead=beat>0 and s.beat_time and now-s.beat_time<.35 and position>=0 and position<=1 and position or nil
  if s.preview_pad and now-(s.preview_started or now)>.25 and not s.playhead then
    set_preview_loop(ui,s.preview_pad,false);s.preview_pad=nil
  end
end

function M.toggle_play(ui,s)
  if s.preview_pad then
    set_preview_loop(ui,s.preview_pad,false)
    ui.app:release_pad_audition(s.preview_pad);s.preview_pad=nil
  elseif s.path then
    set_preview_loop(ui,s.pad,ui.wave_preview_loop==true)
    if ui.app:audition_pad(s.pad,110) then
      s.preview_pad=s.pad;s.preview_started=ui.host.time_precise()
    else set_preview_loop(ui,s.pad,false) end
  end
end

function M.play_from(ui,position,finish)
  local s=ui.sampler
  if not s or not s.path or finish-position<.001 then return end
  if s.preview_pad then ui.app:release_pad_audition(s.preview_pad) end
  set_preview_loop(ui,s.pad,ui.wave_preview_loop==true)
  if ui.app:audition_pad(s.pad,110,0,position,finish) then
    s.preview_pad=s.pad;s.preview_started=ui.host.time_precise()
  else set_preview_loop(ui,s.pad,false) end
end

function M.pitch_controls(ui,controls,id,space)
  local engine=require("ReaDrum.reaper.sampler_engine")
  local r,c=ui.host,ui.ctx
  local fixed=engine.duration_mode(controls)
  local changed,value
  local mixed_width=math.min(146,space-84)
  if fixed==nil then
    changed,value=ui:combo_field("##"..id.."_duration",0,"Duration: mixed\0Preserve duration\0Repitch\0",3,mixed_width)
    ui:tooltip(controls.timing_mode and "Saved pad pitch preserves duration. Piano notes repitch. Choose a shared mode to replace these settings." or "Saved pad pitch changes length. Piano notes preserve duration. Choose a shared mode to replace these settings.")
    changed=changed and value~=0
    value=value==1
  else
    changed,value=r.ImGui_Checkbox(c,"Preserve duration##"..id.."_duration",fixed)
    ui:tooltip("Keep sample length when changing pad tuning or piano pitch. Off lets higher notes play faster and lower notes slower.")
  end
  if changed then
    engine.set_duration(controls,value)
    ui:queue_live_pad_controls(ui.app.selected_pad)
  end
  if fixed~=false then
    local remaining=space-(fixed==nil and mixed_width or r.ImGui_CalcTextSize(c,"Preserve duration")+30)-5
    if remaining>=78 then r.ImGui_SameLine(c,0,5) else remaining=space end
    changed,value=ui:combo_field("##"..id.."_pitch_algorithm",controls.live_algorithm or 0,"Auto\0Smooth\0Drums\0Drums +\0",4,math.min(112,remaining))
    if r.ImGui_IsItemClicked(c,1) then changed,value=true,0 end
    if changed then controls.live_algorithm=value>0 and value or nil;ui:queue_live_pad_controls(ui.app.selected_pad) end
    ui:tooltip("Shared JSFX pitch algorithm. Right-click to reset to Auto.")
  end
end

function M.draw(ui,width,height,C)
  local r,c,app=ui.host,ui.ctx,ui.app
  local s=ui.sampler
  local pad=app:pad()
  local ctrl=pad.default_controls or {}
  local path=type(pad.sample)=="table" and pad.sample.path or pad.sample
  if not s or s.pad~=app.selected_pad or s.rack~=app.rack or s.path~=(path or nil) then s=M.source(ui) end
  s.bounds={ctrl.sample_start or 0,ctrl.sample_end or 1}
  M.update_playhead(ui,s)
  if not ui:begin_panel("##sampler",width,height,r.ImGui_WindowFlags_NoScrollWithMouse()|r.ImGui_WindowFlags_HorizontalScrollbar()) then return end
  local w=math.max(64,r.ImGui_GetContentRegionAvail(c)-4)
  local left=r.ImGui_GetCursorScreenPos(c)
  local right=left+w
  local function same(gap)
    local x=r.ImGui_GetItemRectMax(c)
    if x+(gap or 5)+110<=right then r.ImGui_SameLine(c,0,gap or 5) end
  end
  local function btn(label,size,sel) return ui:button(label,size,26,sel and C.selected or nil) end
  local function info(str) r.ImGui_TextColored(c,C.muted,str) end
  if not ui.wave_grid_visible then
    if btn("Pads",60) then r.ImGui_OpenPopup(c,"##wave_grid") end
    if r.ImGui_BeginPopup(c,"##wave_grid") then ui:right_inspector(360,262);r.ImGui_EndPopup(c) end
    same()
  end
  r.ImGui_TextColored(c,C.text,"Pad "..name(app.selected_pad))
  if path then
    same(8)
    info(path:match("[^/\\]+$") or path)
  end
  r.ImGui_Separator(c)
  local function icon(key,kind,hint,on)
    return ui:icon_button("##wave_"..key,kind,hint,28,26,on,nil,false,true)
  end
  local playing=s.preview_pad~=nil
  if icon("play",playing and "stop" or "play",playing and "Stop preview" or "Play pad. Double-click the waveform to start there.",playing) then M.toggle_play(ui,s) end
  r.ImGui_SameLine(c,0,3)
  if icon("loop","loop","Loop preview within the trim or from the double-click position.",ui.wave_preview_loop==true) then
    ui.wave_preview_loop=not ui.wave_preview_loop
    if s.preview_pad then set_preview_loop(ui,s.preview_pad,ui.wave_preview_loop) end
  end
  r.ImGui_SameLine(c,0,12)
  if icon("previous","previous","Previous sample") then app:cycle_sample(-1) end
  r.ImGui_SameLine(c,0,3)
  if icon("next","next","Next sample") then app:cycle_sample(1) end
  r.ImGui_SameLine(c,0,3)
  if icon("load","load","Load or replace sample") then app:load_selected_sample() end
  r.ImGui_SameLine(c,0,3)
  if icon("clear","trash","Clear sample") then app:clear_selected_sample() end
  r.ImGui_SameLine(c,0,3)
  if icon("reset","reset","Reset pad controls") then app:reset_pad_controls();s=M.source(ui) end
  r.ImGui_SameLine(c,0,10)
  if btn("Normalize",82) then app:normalize_selected_sample() end
  local room=right-r.ImGui_GetItemRectMax(c)-14
  if room>=330 then r.ImGui_SameLine(c,0,14) else room=w end
  ui:pitch_tools(app:pad().default_controls,"wave",room)
  s.points=s.path and ui:sample_waveform_points(s.path,true)
  s.duration=s.path and ui.waveform_duration[s.path]
  local knob_height=w>=786 and 83 or 152
  local wave_height=math.max(115,math.min(420,height-190-knob_height))
  ui:editable_pad_wave(s.path,app:pad().default_controls,w,wave_height,"##large_pad_waveform",function() M.overview(ui,w,C) end)
  ui:wave_pad_knobs(w)
  ui:end_panel(true)
end
return M
