-- @noindex
-- Editor-only processing. A stretch never modifies an existing pad or audio file.
local M={}

-- Correlate positive changes in the peak envelope, with a small preference
-- for whole-beat loop boundaries. Changing the project cannot change the
-- perceived speed of a source file.
function M.detect(points,duration,a,b)
  local hz=#points/duration
  local start,finish=math.floor(a*#points)+1,math.floor(b*#points)
  local n=finish-start+1
  if n/hz<.65 or hz<12 then return end
  local events,avg,last={},0,-math.huge
  for i=start,finish do
    local x=points[i]
    local rise=x-avg
    if rise>.012 and rise>avg*.45 and i-last>.055*hz then
      events[#events+1]={i,math.sqrt(rise)}
      last=i
    end
    avg=avg+(x-avg)*math.min(1,1/(hz*.025))
  end
  if #events<3 then return end
  local best,score=nil,0
  local intervals={}
  for i,e in ipairs(events) do
    for j=i+1,#events do
      local dt=(events[j][1]-e[1])/hz
      if dt>2.5 then break end
      intervals[#intervals+1]={dt,e[2]*events[j][2]}
    end
  end
  for bpm=60,200 do
    local sum=0
    for _,pair in ipairs(intervals) do
      local beats=pair[1]*bpm/60
      local k=math.floor(beats+.5)
      if k>=1 and k<=4 then
        sum=sum+pair[2]*math.max(0,1-math.abs(beats-k)/.075)/k
      end
    end
    local count=(b-a)*duration*bpm/60
    local whole=math.floor(count+.5)
    local align=math.max(0,1-math.abs(count-whole)/.1)
    sum=sum*(1+.3*align)/(1+.32*math.abs(math.log(bpm/112,2)))
    if sum>score then
      score=sum
      best=align>.5 and whole*60/((b-a)*duration) or bpm
    end
  end
  if not best then return end
  -- Compare adjacent octaves using sixteenth-note placement and accents
  -- across a repeated four-beat pattern. Keep the interval estimate on ties.
  local slow=best>105 and best/2 or best
  local step=hz*30/slow
  if slow>=60 and slow<=100.05 and n>=step*8-.5 then
    local accents={0,0,0,0}
    local groups=math.floor((n+.5)/(4*step))
    for j=0,groups*4-1 do
      local center=start+math.floor(j*step+.5)
      local peak=0
      for i=math.max(start,center-math.floor(hz*.02)),math.min(finish,center+math.ceil(hz*.08)) do
        peak=math.max(peak,points[i])
      end
      accents[j%4+1]=accents[j%4+1]+peak
    end
    local between,loose,total=0,0,0
    for _,event in ipairs(events) do
      local tick=(event[1]-start)*4/step
      local nearest=math.floor(tick+.5)
      local weight=event[2]
      if math.abs(tick-nearest)>.24 then loose=loose+weight
      elseif nearest%2==1 then between=between+weight end
      total=total+weight
    end
    -- Swung eighths can land near the extra subdivisions by chance. Only
    -- reward the fast pulse when those hits outweigh off-grid events.
    local fast=loose<total*.14 and between>math.max(total*.12,2*loose)
    if fast then
      best=slow*2
    elseif loose>total*.08 and accents[3]>1.5*math.max(accents[1],accents[2],accents[4]) then
      best=slow
    end
  end
  return math.floor(best*10+.5)/10
end

-- Locate attacks ahead of synthesis. Short peak windows catch kicks and
-- positive high-frequency changes catch hats over a ringing bass note.
local function analyze(job)
  local ch,rate=job.channels,job.rate
  local step=math.max(1,math.floor(rate*.002))
  local count=math.min(step*96,job.frames-job.scanned)
  local got=job.r.PCM_Source_GetPeaks(job.source,rate,job.scanned/rate,ch,count,0,job.scanbuf)&0xfffff
  if got==0 and count<=2 then job.scanned=job.frames;return end
  assert(got>0,"Cannot analyze drum attacks")
  local p=job.scanbuf.table(1,got*ch)
  for k=0,got-1,step do
    local peak,bright,energy,high=0,0,0,0
    for j=k*ch+1,math.min(got,k+step)*ch do
      local v=p[j]
      peak=math.max(peak,math.abs(v))
      energy=energy+v*v
      if j>ch then
        local delta=v-p[j-ch]
        bright=math.max(bright,math.abs(delta))
        high=high+delta*delta
      end
    end
    local frame=job.scanned+k
    if frame-job.last_hit>rate*.041 and
        (peak>job.level*1.95+.025 or bright>job.high*2.45+.028) then
      local h=job.hop
      local target=math.floor(frame*job.ratio+.5)
      local start=math.max(0,((target-h*.55)//h)*h)
      local src=math.max(0,frame-(target-start))
      local next_hit={start=start,src=src,frame=frame,target=target}
      local prev=job.hits[#job.hits]
      if not prev or start>prev.start then job.hits[#job.hits+1]=next_hit end
      job.last_hit=frame
    end
    local hit=job.hits[#job.hits]
    if hit and frame-hit.frame<rate*.045 then
      hit.energy=(hit.energy or 0)+energy
      hit.treble=(hit.treble or 0)+high
      hit.bright=hit.treble>hit.energy*(22000/rate)^2
    end
    job.level=job.level+(peak-job.level)*.17
    job.high=job.high+(bright-job.high)*.17
  end
  job.scanned=job.scanned+got
end

-- Stereo-linked waveform similarity overlap-add. Each hop searches near
-- the ideal source time, so local phase corrections cannot accumulate drift.
local function block(job)
  local h,ch=job.hop,job.channels
  local ideal=math.floor(job.written/job.ratio+.5)
  local hits=job.hits
  while hits[job.index+1] and hits[job.index+1].start<=job.written do job.index=job.index+1 end
  local hit,upcoming=hits[job.index],hits[job.index+1]
  -- Play the attack at unity speed, anchored to its scaled onset. Restrict
  -- time correction to the decay before the next protected attack.
  local pinned=hit and job.written<hit.target+job.rate*.027
  -- Noise-like percussion has no stable period to align. Play short bright
  -- hits once at unity speed instead of repeating pieces of the same hat.
  local boundary=upcoming and upcoming.frame or job.frames
  local natural=hit and hit.bright and boundary-hit.frame<job.rate*.45
  pinned=pinned or natural
  if pinned then ideal=hit.src+job.written-hit.start end
  local remaining=natural and boundary-ideal
  ideal=math.min(ideal,job.frames-1)
  local radius=math.floor(h*.55)
  -- Keep the final overlap search backed by a complete window even when
  -- only a few output frames remain.
  local first=math.max(0,math.min(ideal-radius,job.frames-2*h))
  local frames=math.min(2*h+2*radius+2,job.frames-first)
  local p=job.buffer
  p.clear()
  local got=job.r.PCM_Source_GetPeaks(job.source,job.rate,first/job.rate,ch,frames,0,p)&0xfffff
  assert(got>0,"Cannot read source samples")
  local data=p.table(1,frames*ch)
  local offset=ideal-first
  local tail=job.tail
  if tail and not pinned then
    local maxpos=math.max(0,math.min(frames-h,offset+radius))
    local minpos=hit and math.max(0,hit.frame+math.floor(job.rate*.012)-first) or 0
    if upcoming then maxpos=math.min(maxpos,upcoming.frame-first-h) end
    maxpos=math.max(0,maxpos)
    minpos=math.min(minpos,maxpos)
    local best,lowest=math.max(minpos,math.min(offset,maxpos)),math.huge
    local function search(lo,hi,step)
      for pos=lo,hi,step do
        local error=0
        for j=1,h*ch,math.max(1,h//48)*ch do
          local delta=tail[j]-data[pos*ch+j]
          error=error+delta*delta
          if ch==2 then
            delta=tail[j+1]-data[pos*ch+j+1]
            error=error+delta*delta
          end
        end
        error=error*(1+.25*math.abs(pos-offset)/h)+1e-9*math.abs(pos-offset)
        if error<lowest then best,lowest=pos,error end
      end
    end
    local stride=math.max(2,h//100)
    search(minpos,maxpos,stride)
    search(math.max(minpos,best-stride),math.min(maxpos,best+stride),1)
    offset=best
  end
  local count=math.min(h,job.total-job.written)
  -- Use a power-preserving blend for diffuse cymbal tails, fading back
  -- to linear for coherent audio to avoid boosting correlated waveforms.
  local diffuse=0
  if tail and not pinned then
    local dot,energy=0,0
    for i=1,count*ch,math.max(1,h//96)*ch do
      local a,b=tail[i],data[offset*ch+i] or 0
      dot=dot+a*b
      energy=energy+a*a+b*b
    end
    diffuse=math.max(0,math.min(1,1-2*dot/(energy+1e-10)))
  end
  local fade=pinned and math.max(1,math.min(h*.4,hit.target-job.written)) or h
  local samples={}
  for i=1,count*ch do
    local x=data[offset*ch+i] or 0
    if natural and job.written>hit.start then
      local left=remaining-(i-1)//ch
      x=x*math.min(1,math.max(0,left/(job.rate*.008)))
    elseif tail then
      local t=math.min(1,((i-1)//ch)/fade)
      local mix=t*t*(3-2*t)
      x=tail[i]+(x-tail[i])*mix
      if diffuse>0 then
        local gain=1/math.sqrt(1-2*diffuse*mix*(1-mix))
        x=x*math.min(gain,math.max(1,1/math.max(1e-8,math.abs(x))))
      end
    end
    samples[i]=string.pack("<f",x)
  end
  assert(job.file:write(table.concat(samples)))
  job.tail=tail or {}
  for i=1,h*ch do
    local gain=natural and math.min(1,math.max(0,(remaining-h-(i-1)//ch)/(job.rate*.008))) or 1
    job.tail[i]=(data[(offset+h)*ch+i] or 0)*gain
  end
  job.written=job.written+count
end

function M.close(job)
  if job.source then job.r.PCM_Source_Destroy(job.source);job.source=nil end
  if job.file then job.file:close();job.file=nil end
  if job.partial then os.remove(job.partial);job.partial=nil end
end

function M.start(r,path,ratio,folder,target_bpm)
  local job={r=r,ratio=ratio,written=0,hits={},index=0,level=0,high=0,last_hit=-math.huge,scanned=0}
  local ok,err=pcall(function()
    assert(ratio>=.5 and ratio<=2,"Choose a stretch between 50% and 200%")
    job.source=assert(r.PCM_Source_CreateFromFile(path),"Cannot open source")
    local rate,ch=r.GetMediaSourceSampleRate(job.source),r.GetMediaSourceNumChannels(job.source)
    assert(rate>0 and (ch==1 or ch==2),"Stretch requires mono or stereo audio")
    job.rate,job.channels=rate,ch
    job.frames=math.floor(r.GetMediaSourceLength(job.source)*rate+.5)
    job.total=math.floor(job.frames*ratio+.5)
    job.hop=math.max(8,math.min(math.floor(rate*.012),job.frames//8))
    local bytes=job.total*ch*4
    assert(job.frames>=64 and bytes<0xffffffff-36,"Unsupported audio length")
    job.buffer=r.new_array((4*job.hop+4)*ch*2)
    job.scanbuf=r.new_array(math.max(1,math.floor(rate*.002))*96*ch*2)
    folder=folder or r.GetProjectPath().."/RDXT Stretch"
    r.RecursiveCreateDirectory(folder,0)
    local base=path:match("([^/\\]+)%.[^.]+$") or "Loop"
    if target_bpm then
      base=base:gsub("%d+%.?%d*[%s_-]*[Bb][Pp][Mm]","")..string.format(" %g BPM",target_bpm)
    end
    job.path=folder.."/"..base..string.format(" %.1f%% ",ratio*100)..r.genGuid():sub(2,9)..".wav"
    assert(not r.file_exists(job.path) and not r.file_exists(job.path..".part"),"File name conflict")
    job.file=assert(io.open(job.path..".part","wb"))
    job.partial=job.path..".part"
    assert(job.file:write(string.pack("<c4I4c4c4I4I2I2I4I4I2I2c4I4","RIFF",bytes+36,"WAVE","fmt ",16,3,ch,rate,rate*ch*4,ch*4,32,"data",bytes)))
  end)
  if not ok then M.close(job);return nil,err end
  return job
end

function M.step(job)
  local ok,result=pcall(function()
    local deadline=job.r.time_precise()+.009
    repeat
      if job.scanned<job.frames then analyze(job) else block(job) end
    until job.written>=job.total or job.r.time_precise()>deadline
    if job.written<job.total then return false end
    local closed,err=job.file:close()
    job.file=nil
    assert(closed,err)
    assert(os.rename(job.partial,job.path))
    job.partial=nil
    return job.path
  end)
  if not ok or result then M.close(job) end
  if not ok then return nil,result end
  return result
end
return M
