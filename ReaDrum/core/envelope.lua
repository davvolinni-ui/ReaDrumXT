-- @noindex
local M = {}

M.TIME_TAPER = 3
M.ATTACK_MAX_SECONDS = 0.5
M.HOLD_MAX_SECONDS = 2.0
M.DECAY_MAX_SECONDS = 12.5
M.RELEASE_MAX_SECONDS = 1.0
M.GATE_RELEASE_MAX_SECONDS = 2.0
M.FADE_MAX_SECONDS = 0.1
M.SUSTAIN_FLOOR_DB = -60

local function clamp(value, minimum, maximum)
  return math.max(minimum, math.min(maximum, tonumber(value) or minimum))
end

function M.time_seconds(control, maximum)
  control = clamp(control, 0, 1)
  maximum = math.max(0, tonumber(maximum) or 0)
  return control ^ M.TIME_TAPER * maximum
end

function M.time_control(seconds, maximum)
  seconds = math.max(0, tonumber(seconds) or 0)
  maximum = math.max(0, tonumber(maximum) or 0)
  if maximum == 0 or seconds == 0 then return 0 end
  return clamp((math.min(seconds, maximum) / maximum) ^ (1 / M.TIME_TAPER), 0, 1)
end

function M.sustain_db(amplitude)
  amplitude = clamp(amplitude, 0, 1)
  if amplitude <= 0 then return -math.huge end
  return 20 * math.log(amplitude, 10)
end

function M.sustain_from_db(db)
  db = tonumber(db) or M.SUSTAIN_FLOOR_DB
  if db <= M.SUSTAIN_FLOOR_DB then return 0 end
  return clamp(10 ^ (db / 20), 0, 1)
end

function M.format_time(seconds)
  seconds = math.max(0, tonumber(seconds) or 0)
  if seconds <= 0 then return "OFF" end
  local milliseconds = seconds * 1000
  if milliseconds < 10 then return string.format("%.1f ms", milliseconds) end
  if milliseconds < 1000 then return string.format("%.0f ms", milliseconds) end
  return string.format("%.2f s", seconds)
end

function M.format_sustain(amplitude)
  local db = M.sustain_db(amplitude)
  return db == -math.huge and "-inf dB" or string.format("%.1f dB", db)
end

-- Only for new sounds and explicit resets. Missing saved values still use
-- the original engine fallback below.
function M.cancel_auto_ahd(c)
  c.pending_ahd_decay,c.original_ahd_decay,c.auto_gate_decay=nil,nil,nil
end

function M.default_ahd_decay(playable,gate,c,bpm)
  if c.playback_mode~="gate" then return playable end
  local attack=M.time_seconds(c.attack,M.ATTACK_MAX_SECONDS)
  local hold=M.time_seconds(c.hold,M.HOLD_MAX_SECONDS)
  if (c.hold_beats or 0)>0 then hold=c.hold_beats*60/(bpm or 120) end
  if c.protect_transient then attack=0;hold=math.max(.005,hold) end
  return math.max(0,math.min(playable,gate or playable)-attack-hold)
end

function M.default_adsr_decay(playable,gate,controls)
  local limit=math.min(.150,math.max(0,playable)*.2)
  if gate==nil then return limit end
  local c=controls or {}
  local onset=c.protect_transient and .005 or M.time_seconds(c.attack,M.ATTACK_MAX_SECONDS)
  return math.min(limit,.7*math.max(0,gate-onset))
end

M.DEFAULT_DECAY_CONTROL = M.time_control(0.25, M.DECAY_MAX_SECONDS)

-- Presets use the audible (trimmed and pitched) length of each pad.
M.drum_presets={
  {name="Tight",ahd_gate=.60,attack=0,hold=.015,decay=.28,curve=.18,sustain=0,release=.04,gate_decay=.35},
  {name="Punchy",ahd_gate=.85,attack=0,hold=.06,decay=.48,curve=.22,sustain=10^(-15/20),release=.08,protect=true,gate_decay=.50},
  {name="Short",ahd_gate=.35,attack=0,hold=0,decay=.15,curve=.45,sustain=0,release=.025,gate_decay=.20},
  {name="Natural",ahd_gate=1,attack=0,hold=.75,decay=.25,curve=.7,sustain=1,release=.18,gate_decay=.70},
  {name="Soft Attack",ahd_gate=1,attack=.08,hold=.04,decay=.88,curve=.55,sustain=10^(-5/20),release=.18,gate_attack=.25,gate_decay=.70},
  {name="Tail Cut",ahd_gate=.95,attack=0,hold=.5,decay=.055,adsr_decay=.55,curve=.45,sustain=0,release=.025,gate_decay=.85},
}

function M.apply_drum_preset(c,p,length,gate)
  local adsr=c.envelope_mode=="adsr"
  local key=adsr and "decay" or "ahd_decay"
  c.envelope_enabled=true
  c.protect_transient=p.protect==true
  local attack=math.min(.08,length*p.attack)
  local hold=length*(p.hold or 0)
  local decay=length*(adsr and p.adsr_decay or p.decay)
  -- Bake the selected note into the preset once. Playback reads only the
  -- resulting durations, never the current step or tempo.
  if adsr and c.playback_mode=="gate" and gate and p.gate_decay then
    if p.gate_attack then attack=math.min(attack,gate*p.gate_attack) end
    local onset=p.protect and .005 or attack
    decay=math.min(decay,math.max(0,gate-onset)*p.gate_decay)
  elseif not adsr and c.playback_mode=="gate" and gate and p.ahd_gate then
    local budget=gate*p.ahd_gate
    local total=attack+hold+decay
    if total>budget then
      local scale=budget/total
      attack,hold,decay=attack*scale,hold*scale,decay*scale
    end
    -- The sampler protects 5 ms even when the entire gate is shorter.
    -- Reserve that time before allocating any remaining tail.
    if p.protect and hold<.005 then
      hold=.005
      decay=math.min(decay,math.max(0,budget-hold))
    end
  end
  c.attack=M.time_control(attack,M.ATTACK_MAX_SECONDS)
  c.attack_curve,c.decay_curve=.5,p.curve
  c[key.."_beats"]=nil
  c[key]=M.time_control(decay,M.DECAY_MAX_SECONDS)
  if adsr then
    c.pending_adsr_decay=nil
    c.sustain=p.sustain
    c.release=M.time_control(length*p.release,M.RELEASE_MAX_SECONDS)
    c.release_curve=.5
  else
    M.cancel_auto_ahd(c)
    c.hold_beats=nil
    c.hold=M.time_control(hold,M.HOLD_MAX_SECONDS)
  end
end

-- Match the scheduler: only the final step of a tied note is scaled.
function M.gate_seconds(lane,step,rack,bpm)
  if not step or not step.enabled or step.cut then return nil end
  local scale=clamp(lane.gate_scale or 100,0,200)/100
  if lane.global_gate_enabled~=false then scale=scale*clamp(rack.global_gate_scale or 100,0,200)/100 end
  local gate=clamp(step.gate or 100,0,1600)
  local whole=math.max(0,math.ceil(gate/100)-1)
  local steps=math.min(16,whole+(gate/100-whole)*math.min(2,scale))
  return steps*4*lane.division_num/lane.division_den*60/math.max(1,bpm)
end

function M.tempo(r)
  if r.TimeMap_GetDividedBpmAtTime and r.GetPlayState and r.GetCursorPosition and r.GetPlayPosition then
    local pos=(r.GetPlayState()&1)~=0 and r.GetPlayPosition() or r.GetCursorPosition()
    local bpm=r.TimeMap_GetDividedBpmAtTime(pos)
    if bpm and bpm>0 then return bpm end
  end
  return r.Master_GetTempo and math.max(1,r.Master_GetTempo()) or nil
end

-- Resolve the hit that owns a continuation step. A later hit ends the tie.
function M.selected_gate(app,index,host)
  local lane=app:lane(index)
  local selected=app.selected_step or 1
  if not lane or selected>lane.step_count then return nil end
  for i=selected,1,-1 do
    local step=lane.steps[i]
    if step and step.enabled then
      if i<selected and (step.gate or 100)<=(selected-i)*100 then return nil end
      local bpm=M.tempo(host)
      local seconds=bpm and M.gate_seconds(lane,step,app.rack,bpm)
      if seconds then return seconds,i end
      return nil
    end
  end
  return nil
end

local function curve(x,c)
  return x+2*x*(1-x)*((c or .5)-.5)
end

function M.preview(c,attack,hold,decay,sustain,off,release)
  local function level(t)
    if t<attack then return curve(t/attack,c.attack_curve) end
    local dt=t-attack-hold
    if dt<0 then return 1 end
    if dt>=decay then return sustain end
    return sustain+(1-sustain)*curve(1-dt/decay,c.decay_curve)
  end
  local at_off=off and level(off)
  return function(t)
    if not off or t<off then return level(t) end
    return at_off*curve(math.max(0,1-(t-off)/math.max(.001,release)),c.release_curve)
  end
end

return M
