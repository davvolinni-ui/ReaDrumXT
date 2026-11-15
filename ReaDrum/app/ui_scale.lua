-- @noindex
local M={}
M.MIN_PERCENT=50
M.MAX_PERCENT=200
M.PERCENT_STEP=5
M.DEFAULT=100

-- Keep layout and hit testing in the same logical units. Only convert at
-- the ReaImGui boundary, where coordinates and dimensions are in pixels.
local pixel_arguments={
  BeginChild={3,4}, Button={3,4}, Dummy={2,3}, InvisibleButton={3,4},
  ProgressBar={3,4}, Selectable={5,6}, VSliderDouble={3,4},
  PushClipRect={2,3,4,5}, PushStyleVar={3,4},
  SetCursorPos={2,3}, SetCursorPosX={2}, SetCursorPosY={2},
  SetNextItemWidth={2}, SetNextWindowContentSize={2,3}, SetNextWindowSize={2,3},
  SetScrollX={2}, SetScrollY={2},
  DrawList_AddCircle={2,3,4,7}, DrawList_AddCircleFilled={2,3,4},
  DrawList_AddLine={2,3,4,5,7},
  DrawList_AddRect={2,3,4,5,7,9}, DrawList_AddRectFilled={2,3,4,5,7},
  DrawList_AddRectFilledMultiColor={2,3,4,5},
  DrawList_AddText={2,3}, DrawList_AddTriangleFilled={2,3,4,5,6,7},
  DrawList_PathArcTo={2,3,4}, DrawList_PathStroke={4},
  DrawList_PushClipRect={2,3,4,5},
}

local pixel_results={
  CalcTextSize=true, GetContentRegionAvail=true,
  GetCursorPos=true, GetCursorPosX=true, GetCursorPosY=true, GetCursorScreenPos=true,
  GetItemRectMax=true, GetItemRectMin=true, GetMouseDragDelta=true, GetMousePos=true,
  GetScrollMaxX=true, GetScrollMaxY=true, GetScrollX=true, GetScrollY=true,
  GetStyleVar=true, GetWindowPos=true, GetWindowSize=true,
}

function M.supported(host)
  if not host.ImGui_GetVersion then return false end
  local _, version=host.ImGui_GetVersion()
  return version>=19200
end

function M.read(host)
  local saved=tonumber(host.GetExtState("ReaDrum5k","gui_scale_percent"))
  if saved and saved>=M.MIN_PERCENT and saved<=M.MAX_PERCENT and saved%M.PERCENT_STEP==0 then
    return saved
  end
  return M.DEFAULT
end

function M.host(host, factor)
  if factor==1 then return host end
  local scaled=setmetatable({}, {__index=host})
  for name, indices in pairs(pixel_arguments) do
    local key="ImGui_"..name
    local fn=host[key]
    if fn then
      scaled[key]=function(...)
        local args=table.pack(...)
        for _, index in ipairs(indices) do
          if args[index] then args[index]=args[index]*factor end
        end
        return fn(table.unpack(args,1,args.n))
      end
    end
  end
  for name in pairs(pixel_results) do
    local key="ImGui_"..name
    local fn=host[key]
    if fn then
      scaled[key]=function(...)
        local x,y=fn(...)
        if y then return x/factor,y/factor end
        return x/factor
      end
    end
  end
  scaled.ImGui_SameLine=function(ctx, offset, spacing)
    host.ImGui_SameLine(ctx,offset and offset*factor,spacing and spacing>=0 and spacing*factor or spacing)
  end
  return scaled
end

function M.push(host, ctx, factor)
  if factor==1 then return end
  host.ImGui_PushFont(ctx,nil,host.ImGui_GetFontSize(ctx)*factor)
  local scrollbar_size=host.ImGui_StyleVar_ScrollbarSize()
  local scrollbar_rounding=host.ImGui_StyleVar_ScrollbarRounding()
  local grab_size=host.ImGui_StyleVar_GrabMinSize()
  local inner_spacing=host.ImGui_StyleVar_ItemInnerSpacing()
  local min_size=host.ImGui_StyleVar_WindowMinSize()
  host.ImGui_PushStyleVar(ctx,scrollbar_size,host.ImGui_GetStyleVar(ctx,scrollbar_size)*factor)
  host.ImGui_PushStyleVar(ctx,scrollbar_rounding,host.ImGui_GetStyleVar(ctx,scrollbar_rounding)*factor)
  host.ImGui_PushStyleVar(ctx,grab_size,host.ImGui_GetStyleVar(ctx,grab_size)*factor)
  local x,y=host.ImGui_GetStyleVar(ctx,inner_spacing)
  host.ImGui_PushStyleVar(ctx,inner_spacing,x*factor,y*factor)
  x,y=host.ImGui_GetStyleVar(ctx,min_size)
  host.ImGui_PushStyleVar(ctx,min_size,x*factor,y*factor)
end

function M.pop(host, ctx, factor)
  if factor==1 then return end
  host.ImGui_PopStyleVar(ctx,5)
  host.ImGui_PopFont(ctx)
end

return M
