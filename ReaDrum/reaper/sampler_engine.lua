-- @noindex
local allocator = require("ReaDrum.core.engine_allocator")
local envelope = require("ReaDrum.core.envelope")
local bank = require("ReaDrum.reaper.sampler_bank")

local M = {}
local dispatcher_reloaded = setmetatable({}, { __mode = "k" })
local banks_reloaded = setmetatable({}, { __mode = "k" })
local fx_prefixes={"JS: ReaDrumXT/ReaDrum/ReaDrum/","JS: ReaDrum/"}

-- ReaPack namespaces installed files by repository and package category. Keep
-- the original direct-install name as a fallback for existing projects and
-- developer installs.
function M.add_fx(host,track,name)
  for _,prefix in ipairs(fx_prefixes) do
    local fx=host.TrackFX_AddByName(track,prefix..name,false,-1)
    if fx and fx>=0 then return fx end
  end
  return -1
end

local function sample_path(sample)
  if type(sample) == "table" then return sample.path end
  return sample
end

local function normalized_gain(value)
  value = math.max(0, math.min(1, tonumber(value) or 0.354))
  return value == 0 and 0 or (value / 0.5) ^ 2
end

-- Old pads could preserve duration for either source of pitch independently.
function M.duration_mode(c)
  if c.preserve_duration~=nil then return c.preserve_duration end
  local pad_fixed=c.timing_mode=="stretch" or c.timing_mode=="sync"
  if pad_fixed~= (not c.piano_follow_pitch) then return nil end
  return pad_fixed
end

function M.set_duration(c,on)
  c.preserve_duration=on
  c.piano_follow_pitch=nil
  c.timing_mode=nil
end

function M.controls_from_pad(pad, output_pair, sample_slot, audible, soft_drive_version)
  local controls = pad.default_controls or {}
  local filter_types={off=0,lowpass=1,highpass=2,bandpass=3}
  local drive_mode=controls.drive_character=="soft" and (soft_drive_version==2 and 2 or 1) or 0
  if controls.drive_boost==true then
    local hard=controls.drive_boost_version==2 and 5 or 3
    drive_mode=drive_mode==0 and hard or hard+1
  end
  local gate_mode = controls.playback_mode == "gate"
  local envelope_enabled = controls.envelope_enabled == true or controls.envelope_enabled == 1
  local envelope_mode = controls.envelope_mode == "ahd" and "ahd" or "adsr"
  local transpose = controls.transpose_semitones
  local cents = controls.tune_cents
  if transpose == nil and cents == nil then
    local total = ((tonumber(controls.pitch) or 0.5) - 0.5) * 160
    transpose = math.floor(total + (total >= 0 and 0.5 or -0.5))
    cents = math.floor((total - transpose) * 100 + 0.5)
  end
  return {
    gain = normalized_gain(controls.volume),
    pan = math.max(-1, math.min(1, ((tonumber(controls.pan) or 0.5) - 0.5) * 2)),
    tune_semitones = transpose or 0,
    tune_cents = cents or 0,
    -- UI values are normalized, but the engine receives real sampler times.
    -- These ranges keep drum envelopes useful while remaining sample-rate independent.
    attack_seconds = envelope_enabled and envelope.time_seconds(controls.attack or 0, envelope.ATTACK_MAX_SECONDS) or 0,
    hold_seconds = envelope_enabled and envelope_mode == "ahd" and envelope.time_seconds(controls.hold or 0, envelope.HOLD_MAX_SECONDS) or 0,
    decay_seconds = envelope_enabled and envelope.time_seconds(
      envelope_mode == "ahd" and (controls.ahd_decay or controls.decay or envelope.DEFAULT_DECAY_CONTROL)
        or (controls.decay or envelope.DEFAULT_DECAY_CONTROL),
      envelope.DECAY_MAX_SECONDS) or 0,
    sustain_gain = not envelope_enabled and 1 or (envelope_mode == "adsr" and math.max(0, math.min(1, tonumber(controls.sustain) or 1)) or 0),
    envelope_mode = envelope_enabled and envelope_mode == "ahd" and 1 or 0,
    -- ADSR release owns note-off only while the advanced envelope is enabled.
    -- Otherwise Gate mode uses its dedicated short release/de-click time.
    release_seconds = envelope_enabled and envelope_mode == "adsr"
      and envelope.time_seconds(controls.release or 0, envelope.RELEASE_MAX_SECONDS)
      or math.max(0, math.min(envelope.GATE_RELEASE_MAX_SECONDS, (tonumber(controls.gate_release_ms) or 10) / 1000)),
    sample_start = tonumber(controls.sample_start) or 0,
    sample_end = tonumber(controls.sample_end) or 1,
    polyphony = pad.polyphony or 16,
    self_choke = pad.self_choke ~= false,
    choke_group = pad.choke_group,
    obey_note_offs = gate_mode,
    decay_beats = envelope_enabled and (envelope_mode=="ahd" and controls.ahd_decay_beats or (envelope_mode=="adsr" and controls.decay_beats)) or 0,
    protect_transient = envelope_enabled and controls.protect_transient==true,
    envelope_v2 = envelope_enabled and controls.envelope_v2==true,
    attack_curve = envelope_enabled and controls.attack_curve or .5,
    decay_curve = envelope_enabled and controls.decay_curve or .5,
    release_curve = envelope_enabled and envelope_mode=="adsr" and gate_mode and controls.release_curve or .5,
    hold_beats = envelope_enabled and envelope_mode=="ahd" and controls.hold_beats or 0,
    output_pair = output_pair,
    minimum_velocity_gain = tonumber(controls.minimum_velocity_gain) or 0,
    -- Power-scaled controls devote most travel to short drum-safe boundary
    -- fades while preserving true zero and a 100 ms maximum.
    fade_in = envelope.time_seconds(controls.fade_in or 0, envelope.FADE_MAX_SECONDS),
    fade_out = envelope.time_seconds(controls.fade_out or 0, envelope.FADE_MAX_SECONDS),
    fade_in_curve = math.max(0, math.min(1, tonumber(controls.fade_in_curve) or .5)),
    fade_out_curve = math.max(0, math.min(1, tonumber(controls.fade_out_curve) or .5)),
    sample_slot = math.max(0,math.min(15,math.floor(tonumber(sample_slot) or (((tonumber(pad.logical_index) or 1)-1)%16)))),
    reverb_send = math.max(0,math.min(1,tonumber(controls.reverb_send) or 0)),
    delay_send = math.max(0,math.min(1,tonumber(controls.delay_send) or 0)),
    invert_polarity = controls.invert_polarity==true,
    pad_delay_ms = math.max(0,math.min(30,tonumber(controls.pad_delay_ms) or 0)),
    stretch_ratio = math.max(.5,math.min(2,tonumber(controls.stretch_ratio) or 1)),
    timing_mode = controls.preserve_duration and "stretch" or controls.timing_mode, source_bpm = controls.source_bpm,
    live_algorithm = controls.live_algorithm,
    piano_follow_pitch = controls.preserve_duration==false or controls.piano_follow_pitch==true,
    stretch_v2 = controls.stretch_v2==true,
    drum_stretch = controls.drum_stretch==true,
    -- A tiny positive value represents immediate legato (one-sample retarget)
    -- while preserving 0 as a true retrigger when Legato is disabled.
    glide_seconds = controls.legato_enabled==false and 0 or math.max(0.000001,math.min(2,tonumber(controls.glide) or 0)),
    slide_retrigger = controls.slide_retrigger~=false,
    slide_crossfade_seconds = math.max(0,math.min(.1,(tonumber(controls.slide_crossfade_ms) or 20)/1000)),
    audible = audible~=false,
    filter_type = filter_types[controls.filter_type] or 0,
    filter_cutoff_hz = math.max(20,math.min(20000,tonumber(controls.filter_cutoff_hz) or 20000)),
    filter_resonance = math.max(0,math.min(1,tonumber(controls.filter_resonance) or 0)),
    drive = math.max(0,math.min(1,tonumber(controls.drive) or 0)),
    drive_character = drive_mode,
  }
end

local function bank_name(bank_index)
  return string.format("ReaDrum Sampler Bank %s", string.char(65 + bank_index))
end

function M.find_bank(host, track, bank_index)
  local wanted = bank_name(bank_index)
  for fx = 0, host.TrackFX_GetCount(track) - 1 do
    local ok, renamed = host.TrackFX_GetNamedConfigParm(track, fx, "renamed_name")
    if ok and renamed == wanted then return fx end
  end
end

local function remove_sampler_banks(host,track,keep_bank_index)
  if not host.TrackFX_Delete then return 0 end
  local removed=0
  for fx=host.TrackFX_GetCount(track)-1,0,-1 do
    local ok,renamed=host.TrackFX_GetNamedConfigParm(track,fx,"renamed_name")
    local bank_index=ok and type(renamed)=="string" and renamed:match("^ReaDrum Sampler Bank ([A-H])$")
    bank_index=bank_index and (bank_index:byte()-string.byte("A")) or nil
    if bank_index and bank_index~=keep_bank_index then host.TrackFX_Delete(track,fx);removed=removed+1 end
  end
  return removed
end

function M.ensure_bank(host, track, bank_index, namespace, hide_editor)
  local fx=M.find_bank(host, track, bank_index)
  if fx==nil then
    fx=bank.add(host,track,bank_index,namespace)
    local reloaded=banks_reloaded[track]or{};banks_reloaded[track]=reloaded;reloaded[bank_index]=true
    return fx,bank.bind(host,track,fx,bank_index,namespace)
  end
  local reloaded=banks_reloaded[track]or{};banks_reloaded[track]=reloaded
  if not reloaded[bank_index] and host.TrackFX_SetOffline then
    reloaded[bank_index]=true;host.TrackFX_SetOffline(track,fx,true);host.TrackFX_SetOffline(track,fx,false)
  end
  -- Repair banks created before engine namespaces existed, and keep restored
  -- projects attached to their own command/control mailbox.
  local wanted_namespace=(namespace or 0)%(bank.MAX_NAMESPACE+1)
  if host.TrackFX_SetParam then
    local current_bank=host.TrackFX_GetParam and host.TrackFX_GetParam(track,fx,0)
    local current_namespace=host.TrackFX_GetParam and host.TrackFX_GetParam(track,fx,4)
    if current_bank==nil or math.abs(current_bank-bank_index)>.001 then host.TrackFX_SetParam(track,fx,0,bank_index) end
    if current_namespace==nil or math.abs(current_namespace-wanted_namespace)>.001 then host.TrackFX_SetParam(track,fx,4,wanted_namespace) end
  else
    host.TrackFX_SetParamNormalized(track,fx,0,bank_index/7)
    host.TrackFX_SetParamNormalized(track,fx,4,wanted_namespace/bank.MAX_NAMESPACE)
  end
  if hide_editor and host.TrackFX_Show then host.TrackFX_Show(track,fx,2) end
  return fx,bank.bind(host,track,fx,bank_index,namespace)
end

function M.ensure_dispatcher(host, track)
  for fx = 0, host.TrackFX_GetCount(track) - 1 do
    local ok, name = host.TrackFX_GetFXName(track, fx, "")
    if ok and name:find("ReaDrum Round Robin Dispatcher", 1, true) then
      -- REAPER keeps an already-instantiated JSFX compiled after its source is
      -- updated on disk.  Reload this infrastructure effect once per script
      -- launch so fixes to its audio-thread scheduler actually take effect.
      -- Offline/online preserves the instance and all published parameters.
      if not dispatcher_reloaded[track] and host.TrackFX_SetOffline then
        dispatcher_reloaded[track] = true
        host.TrackFX_SetOffline(track, fx, true)
        host.TrackFX_SetOffline(track, fx, false)
      end
      return fx
    end
  end
  local fx = M.add_fx(host,track,"ReaDrum_RoundRobinDispatcher")
  assert(fx and fx >= 0, "ReaDrum dispatcher is not installed")
  if host.TrackFX_Show then host.TrackFX_Show(track, fx, 2) end
  return fx
end

function M.ensure_send_fx(host,track)
  host.SetMediaTrackInfo_Value(track,"I_NCHAN",96)
  local count=host.TrackFX_GetCount(track)
  for fx=0,count-1 do
    local ok,name=host.TrackFX_GetFXName(track,fx,"")
    if ok and name:find("ReaDrum Shared Send FX",1,true) then
      if fx~=count-1 and host.TrackFX_CopyToTrack then
        host.TrackFX_CopyToTrack(track,fx,track,count,true);fx=count-1
      end
      if host.TrackFX_Show then host.TrackFX_Show(track,fx,2) end
      return fx
    end
  end
  local fx=M.add_fx(host,track,"ReaDrum_SendFX")
  assert(fx and fx>=0,"ReaDrum shared send FX is not installed")
  if host.TrackFX_Show then host.TrackFX_Show(track,fx,2) end
  return fx
end

function M.remove_send_fx(host,track)
  if not host.TrackFX_Delete then return 0 end
  local removed=0
  for fx=host.TrackFX_GetCount(track)-1,0,-1 do
    local ok,name=host.TrackFX_GetFXName(track,fx,"")
    if ok and name:find("ReaDrum Shared Send FX",1,true) then host.TrackFX_Delete(track,fx);removed=removed+1 end
  end
  return removed
end

local function request_sample(host,entry,now)
  entry.token=bank.load(host,entry.bank-1,entry.slot-1,entry.path,entry.namespace)
  entry.ready=false
  entry.requested_at=now
  entry.retry_at,entry.load_failed,entry.retries=nil,nil,0
end

function M.reconcile(host, track, rack, previous, bank_tracks, pad_ids)
  previous = previous or {}
  host.SetMediaTrackInfo_Value(track, "I_NCHAN", 96)
  M.ensure_dispatcher(host, track)
  if bank_tracks then
    remove_sampler_banks(host,track,nil)
    for bank_number,worker in pairs(bank_tracks) do remove_sampler_banks(host,worker,bank_number-1) end
  end
  local pads = assert(allocator.allocate(rack.pads))
  local outputs = assert(allocator.allocate_outputs(rack.outputs))
  local namespace=math.max(0,math.min(bank.MAX_NAMESPACE,math.floor(tonumber(rack.engine_namespace) or 0)))
  local next_cache, report = {}, { banks = 0, controls = 0, loads = 0, clears = 0 }
  local reserved={}
  for _,pad in ipairs(rack.pads) do
    local prior=previous[pad.id]
    local location=pads.by_pad_id[pad.id]
    local target_track=bank_tracks and bank_tracks[location.bank] or track
    if type(prior)=="table" and prior.path==sample_path(pad.sample) and prior.bank==location.bank
      and prior.namespace==namespace and prior.track==target_track then
      reserved[prior.bank..":"..prior.slot]=pad.id
    end
  end
  -- Build the new cache before touching any sampler slots.  A pad move can be
  -- a swap: clearing old slots after writing the new destinations would erase
  -- the samples that were just moved into those slots.
  for _, pad in ipairs(rack.pads) do
    local path = sample_path(pad.sample)
    if type(path) == "string" and path ~= "" then
      local location = assert(pads.by_pad_id[pad.id])
      local prior=previous[pad.id]
      local target_track=bank_tracks and bank_tracks[location.bank] or track
      local reuse=type(prior)=="table" and prior.path==path and prior.bank==location.bank
        and prior.namespace==namespace and prior.track==target_track
      local entry
      if reuse then
        entry=prior
      else
        local slot=location.slot
        if reserved[location.bank..":"..slot] then
          for candidate=1,16 do
            if not reserved[location.bank..":"..candidate] then slot=candidate;break end
          end
        end
        reserved[location.bank..":"..slot]=pad.id
        entry={bank=location.bank,slot=slot,path=path,ready=false,needs_load=true}
      end
      entry.signature=table.concat({path,entry.bank,entry.slot},"\0")
      entry.logical_bank,entry.logical_slot=location.bank,location.slot
      entry.namespace=namespace
      entry.track=target_track
      next_cache[pad.id]=entry
    end
  end
  local occupied={}
  for _,entry in pairs(next_cache) do
    occupied[(entry.bank or 0)..":"..(entry.slot or 0)]=true
  end
  for pad_id, prior in pairs(previous) do
    local current=next_cache[pad_id]
    local prior_signature=type(prior)=="table"and prior.signature or prior
    local current_signature=type(current)=="table"and current.signature or current
    if current_signature ~= prior_signature then
      local old_bank,old_slot
      if type(prior)=="table" then old_bank,old_slot=prior.bank,prior.slot
      else local _;_,old_bank,old_slot=tostring(prior):match("^(.-)%z(%d+)%z(%d+)$");old_bank,old_slot=tonumber(old_bank),tonumber(old_slot) end
      if old_bank and old_slot and not occupied[old_bank..":"..old_slot] then
        bank.clear(host, old_bank - 1, old_slot - 1,type(prior)=="table" and prior.namespace or namespace)
        report.clears = report.clears + 1
      end
    end
  end
  local ensured = {}
  for bank_number,worker in pairs(bank_tracks or {}) do
    if M.find_bank(host,worker,bank_number-1)~=nil then
      local _,bound=M.ensure_bank(host,worker,bank_number-1,namespace,true)
      ensured[bank_number]={bound=bound}
    end
  end
  local any_solo=false
  for _,candidate in ipairs(rack.pads or {}) do if candidate.sample~=false and candidate.sample~=nil and candidate.soloed==true then any_solo=true;break end end
  for _, pad in ipairs(rack.pads) do
    local path = sample_path(pad.sample)
    if type(path) == "string" and path ~= "" then
      local location = assert(pads.by_pad_id[pad.id])
      if not ensured[location.bank] then
        local _,bound=M.ensure_bank(host,(bank_tracks and bank_tracks[location.bank])or track,location.bank-1,namespace,true)
        ensured[location.bank] = {bound=bound}
      end
      local pair = assert(outputs.by_output_id[pad.output_id])
      local entry=next_cache[pad.id]
      if ensured[location.bank].bound then entry.needs_load=true;entry.ready=false end
      local audible=pad.muted~=true and(not any_solo or pad.soloed==true)
      entry.controls=M.controls_from_pad(pad,pair,entry.slot-1,audible,rack.soft_drive_version)
      bank.publish_controls(host,location.bank-1,location.slot-1,entry.controls,namespace)
      report.controls = report.controls + 1
      local retry=(entry.load_failed or entry.retry_at) and (not pad_ids or pad_ids[pad.id])
      if entry.needs_load or retry then
        request_sample(host,entry,host.time_precise and host.time_precise() or 0)
        entry.signature=table.concat({path,entry.bank,entry.slot},"\0")
        entry.needs_load=nil
        report.loads = report.loads + 1
      end
    end
  end
  -- Empty pads must also erase restored slots and controls. A fresh Lua
  -- cache has no previous entries with which to discover those stale slots.
  for bank_number in pairs(ensured) do
    report.banks=report.banks+1
    for slot=1,16 do
      if not occupied[bank_number..":"..slot] then
        bank.clear(host,bank_number-1,slot-1,namespace)
      end
      if not pads.banks[bank_number][slot] or not next_cache[pads.banks[bank_number][slot]] then
        bank.publish_controls(host,bank_number-1,slot-1,{gain=0,audible=false,output_pair=0},namespace)
      end
    end
  end
  -- Dedicated channel pairs 17/18 feed external AUX tracks. Retire the old
  -- built-in reverb/delay processor so it cannot consume or duplicate them.
  M.remove_send_fx(host,track)
  return next_cache, report
end

-- Keep the cursor outside the pad map. A stalled bank must not monopolize
-- the per-frame status budget while later pads have already decoded.
local poll_cursor=setmetatable({},{__mode="k"})

function M.poll(host, track, cache, limit)
  limit=limit or 4
  local checked,ready,failed,lost_tracks=0,0,0,0
  local now=host.time_precise and host.time_precise() or 0
  local pending,failed_pad={}
  local rebound={}
  local playing=host.GetPlayState and ((host.GetPlayState() or 0)&1)~=0
  for pad_id,entry in pairs(cache or {}) do
    local bank_track=type(entry)=="table" and (entry.track or track) or nil
    local track_valid=bank_track~=nil and (not host.ValidatePtr or host.ValidatePtr(bank_track,"MediaTrack*"))
    if type(entry)=="table" and track_valid and not rebound[entry.bank] then
      local _,bound=M.ensure_bank(host,bank_track,entry.bank-1,entry.namespace,false)
      rebound[entry.bank]=true
      if bound then
        -- A late compile/restore creates a new FX session. Its old mailbox was
        -- discarded; republish this bank's authoritative cached assignments.
        local occupied,logical_occupied={},{}
        for _,candidate in pairs(cache) do
          if type(candidate)=="table" and candidate.bank==entry.bank then
            occupied[candidate.slot]=true
            logical_occupied[candidate.logical_slot]=true
            if candidate.controls then bank.publish_controls(host,candidate.bank-1,candidate.logical_slot-1,candidate.controls,candidate.namespace) end
            request_sample(host,candidate,now)
          end
        end
        for slot=1,16 do
          if not occupied[slot] then
            bank.clear(host,entry.bank-1,slot-1,entry.namespace)
          end
          if not logical_occupied[slot] then
            bank.publish_controls(host,entry.bank-1,slot-1,{gain=0,audible=false,output_pair=0},entry.namespace)
          end
        end
      end
    end
    if type(entry)=="table" and not track_valid then
      -- Managed tracks are disposable. A user can delete them between defer
      -- cycles, so never pass the retained MediaTrack pointer back to REAPER.
      -- The controller will reconstruct this cache entry from saved rack data.
      cache[pad_id]=nil;lost_tracks=lost_tracks+1
    elseif type(entry)=="table" and entry.ready then
      -- Status is historical. Verify the JSFX still has committed slot
      -- metadata so a recompile/rebind cannot leave a pad permanently silent.
      local live=bank.live(host,entry.bank-1,entry.slot-1,entry.namespace)
      if live.frames<=0 or live.generation~=(entry.token or 0) then
        entry.live_missing_at=entry.live_missing_at or now
        if not playing and now-entry.live_missing_at>=0.75 then
          entry.live_missing_at=nil
          request_sample(host,entry,now)
        end
      else
        entry.live_missing_at=nil
      end
    elseif type(entry)=="table" and not entry.load_failed and now>=(entry.retry_at or 0) then
      pending[#pending+1]=entry
    end
  end
  if #pending>0 then
    local cursor=poll_cursor[cache] or 0
    checked=math.min(limit,#pending)
    for offset=0,checked-1 do
      local entry=pending[(cursor+offset)%#pending+1]
      local status=bank.status(host,entry.bank-1,entry.slot-1,entry.namespace)
      local live=bank.live(host,entry.bank-1,entry.slot-1,entry.namespace)
      if status.token==entry.token and status.code==1 and status.frames>0 and live.generation==entry.token and live.frames>0 then
        entry.ready=true;entry.frames=status.frames;entry.channels=status.channels;ready=ready+1
      elseif status.token==entry.token and status.code==1 and status.frames>0 then
        -- Decode completed; wait for the audio thread to atomically commit it.
      else
        local rejected=status.token==entry.token and status.code<0
        -- Preserve tokens for slow decodes still in the mailbox.
        local lost=now-(entry.requested_at or 0)>2 and
          not bank.has_load_request(host,entry.bank-1,entry.slot-1,entry.token,entry.namespace)
        local retries=entry.retries or 0
        if rejected or lost then
          if retries>=3 then
            entry.load_failed=true
            failed_pad=(entry.bank-1)*16+(entry.logical_slot or entry.slot)
            failed=failed+1
          elseif rejected and not entry.retry_at then
            entry.retry_at=now+2^retries
          else
            request_sample(host,entry,now)
            entry.retries=retries+1
          end
        end
      end
    end
    poll_cursor[cache]=(cursor+checked)%#pending
  end
  return {checked=checked,ready=ready,failed=failed,failed_pad=failed_pad,lost_tracks=lost_tracks}
end

local function pad_publication(rack,pad,cache_entry,audible)
  local logical_index = assert(tonumber(pad.logical_index), "pad logical index is required")
  local bank_index = math.floor((logical_index - 1) / 16)
  local slot_index = (logical_index - 1) % 16
  local output_pair
  for index, output in ipairs(rack.outputs or {}) do
    if output.id == pad.output_id then output_pair = index - 1; break end
  end
  assert(output_pair ~= nil, "pad references an unknown logical output")
  local namespace=math.max(0,math.min(bank.MAX_NAMESPACE,math.floor(tonumber(rack.engine_namespace) or 0)))
  local sample_slot=cache_entry and cache_entry.bank==bank_index+1 and cache_entry.slot-1 or slot_index
  if audible==nil then
    local any_solo=false
    for _,candidate in ipairs(rack.pads or {}) do if candidate.sample~=false and candidate.sample~=nil and candidate.soloed==true then any_solo=true;break end end
    audible=pad.muted~=true and(not any_solo or pad.soloed==true)
  end
  return bank_index,slot_index,namespace,M.controls_from_pad(pad,output_pair,sample_slot,audible,rack.soft_drive_version)
end

-- A live drag only changes the small gmem control packet. Structural loading
-- has already created the bank, so avoid rescanning and rewriting the FX chain
-- on every mouse sample.
function M.publish_pad_controls(host,rack,pad,cache_entry,audible)
  local bank_index,slot_index,namespace,controls=pad_publication(rack,pad,cache_entry,audible)
  if cache_entry then cache_entry.controls=controls end
  return bank.publish_controls(host,bank_index,slot_index,controls,namespace)
end

function M.publish_pad(host, track, rack, pad, cache_entry)
  local bank_index,slot_index,namespace,controls=pad_publication(rack,pad,cache_entry)
  if cache_entry then cache_entry.controls=controls end
  M.ensure_bank(host,track,bank_index,namespace)
  return bank.publish_controls(host,bank_index,slot_index,controls,namespace)
end

return M
