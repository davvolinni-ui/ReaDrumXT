-- @noindex
local M={}
M.notes={"C","C#","D","D#","E","F","F#","G","G#","A","A#","B"}
function M.tune(c,target)
  local delta=(target-c.root_note+6)%12-6
  c.transpose_semitones=delta
  c.tune_cents=-(c.root_cents or 0)
end

-- Pool harmonic peaks across evenly spaced windows of the selected trim.
-- Tonal one-shots use the dominant stable peak. Loops use a key profile.
function M.analyze(r,path,a,b)
  local src=r.PCM_Source_CreateFromFile(path)
  if not src then return end
  local rate=r.GetMediaSourceSampleRate(src)
  local length=r.GetMediaSourceLength(src)
  local n=8192
  local frames=math.floor(length*(b-a)*rate)
  if frames<1024 then r.PCM_Source_Destroy(src);return end
  local windows=math.min(32,math.max(1,math.ceil(frames/n)))
  local peaks,fft=r.new_array(2*n),r.new_array(n)
  local chroma,votes,cents={},{},{}
  for i=0,11 do chroma[i],votes[i],cents[i]=0,0,0 end
  local valid=0
  for w=1,windows do
    local start=a*length+math.max(0,frames-n)*(w-1)/math.max(1,windows-1)/rate
    local size=math.min(n,frames)
    peaks.clear()
    local got=r.PCM_Source_GetPeaks(src,rate,start,1,size,0,peaks)&0xfffff
    if got>1023 then
      local x=peaks.table(1,got)
      for i=1,got do x[i]=x[i]*(.5-.5*math.cos(2*math.pi*(i-1)/(got-1))) end
      fft.clear();fft.copy(x);fft.fft_real(n,true)
      local z=fft.table()
      local p,total,top,at={},0,0,0
      local lo,hi=math.max(2,math.ceil(30*n/rate)),math.min(n//2-2,math.floor(1800*n/rate))
      for i=lo-1,hi+1 do
        local e=z[2*i+1]^2+z[2*i+2]^2
        p[i]=e;total=total+e
        if i>=lo and i<=hi and e>top then top,at=e,i end
      end
      if top>1e-5 and top>total*.075 then
        valid=valid+1
        for i=lo,hi do
          if p[i]>=p[i-1] and p[i]>p[i+1] and p[i]>top*.04 then
            local l,m,h=math.log(p[i-1]+1e-15),math.log(p[i]),math.log(p[i+1]+1e-15)
            local freq=(i+.5*(l-h)/(l-2*m+h))*rate/n
            local note=69+12*math.log(freq/440,2)
            local nearest=math.floor(note+.5)
            local k=nearest%12
            chroma[k]=chroma[k]+math.sqrt(p[i]/top)
            if i==at then
              votes[k]=votes[k]+1;cents[k]=cents[k]+100*(note-nearest)
            end
          end
        end
      end
    end
  end
  r.PCM_Source_Destroy(src)
  if valid<math.ceil(windows*.3) then return end
  for k=0,11 do
    if votes[k]>=valid*.72 then return k,"note",math.floor(cents[k]/votes[k]+.5) end
  end
  if valid<4 then return end
  local profiles={{6.35,2.23,3.48,2.33,4.38,4.09,2.52,5.19,2.39,3.66,2.29,2.88},
                  {6.33,2.68,3.52,5.38,2.6,3.53,2.54,4.75,3.98,2.69,3.34,3.17}}
  local best,nextbest,root,quality=-2,-2
  for j,profile in ipairs(profiles) do
    for k=0,11 do
      local a1,b1,ab,aa,bb=0,0,0,0,0
      for i=0,11 do
        local x,y=chroma[(i+k)%12],profile[i+1]
        a1,b1,ab,aa,bb=a1+x,b1+y,ab+x*y,aa+x*x,bb+y*y
      end
      local score=(12*ab-a1*b1)/math.sqrt(math.max(1e-12,(12*aa-a1*a1)*(12*bb-b1*b1)))
      if score>best then nextbest,best,root,quality=best,score,k,j==1 and "major" or "minor"
      elseif score>nextbest then nextbest=score end
    end
  end
  if best>.65 and best-nextbest>.06 then return root,quality,0 end
end

return M
