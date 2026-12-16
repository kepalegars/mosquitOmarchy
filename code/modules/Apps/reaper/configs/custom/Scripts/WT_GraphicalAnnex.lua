sTitle = "WT Graphical Annex"
sVersion = "231126"

reaper.set_action_options(1 | 4) -- flag&1: script will auto-terminate if re-launched while already running. flag&4: set script toggle state on
reaper.ClearConsole()
local function msg(str)
  if type(str) == "table" then
    local t = {}
    for _, v in ipairs(str) do if type(v) == "number" or type(v) == "string" then t[#t + 1] = tostring(v) end end
    reaper.ShowConsoleMsg(table.concat(t, ", ") .. '\n')
  else reaper.ShowConsoleMsg(tostring(str) .. '\n')
  end
end
OS = reaper.GetOS()
local _, _scriptFull, _, _cmdID = reaper.get_action_context()
script_path = _scriptFull:match('^.*[/\\]'):sub(1,-2)

function slashFix(path) -- Windows wants backslashes
  if OS:find("Win") ~= nil then return (path:gsub("/","\\")) end
  return path
end

local v, vd = (reaper.GetAppVersion()):match("(%d+)%.(%d+)")

local vIsDev = reaper.GetAppVersion():find("+dev", 1, true) ~= nil
if not (tonumber(v) and (tonumber(v)>7 or (tonumber(v)==7 and tonumber(vd) and tonumber(vd)>=86))) then
  reaper.ShowMessageBox("WT Graphical Annex requires REAPER 7.86 or later.", "REAPER version not compatible", 0)
end

function toNearestPixel(n) return math.floor(n + 0.5) end -- round a fractional pixel coordinate/size to the nearest whole pixel

function math.Clamp(val, min, max)
  return math.min(math.max(val, min), max)
end

function math.Round(number, decimalPlaces) 
  local precision = 10^(decimalPlaces*-1)
  local number = number + (precision / 2); -- make value >#.5 round up and <#.5 to round down.
  return math.floor(number / precision) * precision
end


---------- EXT STATE -----------

function extNum(key, default) return tonumber(reaper.GetExtState(sTitle, key)) or default end
function extStr(key, default)
  local str = reaper.GetExtState(sTitle, key)
  if str == '' then return default end -- no key also returns as ''
  return str
end
function extCol(key, nativeDefault) return {reaper.ColorFromNative(extNum(key, nativeDefault))} end
function extVal(key, default) -- the {value=} format thing
  if type(default) == 'number' then return {value = extNum(key, default)} end
  return {value = extStr(key, default)}
end

gfx.init(sTitle, extNum("wndw", 600), extNum("wndh", 600), extNum("dock", 0), extNum("wndx", 100), extNum("wndy", 50))

cableStyleAssign = {
  master = extNum("cableStyleAssignMaster", 3),
  send = extNum("cableStyleAssignSend", 6),
  send3plus = extNum("cableStyleAssignSend3plus", 5),
  sendMute = extNum("cableStyleAssignSendMute", 7),
  sendMidi = extNum("cableStyleAssignSendMidi", 8),
  receive = extNum("cableStyleAssignReceive", 4),
  receive3plus = extNum("cableStyleAssignReceive3plus", 5),
  receiveMute = extNum("cableStyleAssignReceiveMute", 7),
  receiveMidi = extNum("cableStyleAssignReceiveMidi", 8)
  }
  
cableCols = {
  master = extCol("cableColMaster", 9013633),
  send = extCol("cableColSend", 9013633),
  receive = extCol("cableColReceive", 9013633),
  send3plus = extCol("cableColSend3plus", 9013633),
  receive3plus = extCol("cableColReceive3plus", 9013633),
  sendMute = extCol("cableColSendMute", 3750312),
  receiveMute = extCol("cableColReceiveMute", 3750312),
  sendMidi = extCol("cableColSendMidi", 9013633),
  receiveMidi = extCol("cableColReceiveMidi", 9013633)
}

cableUseCCol = {
  master = extNum("cableUseCColMaster", 1),
  send = extNum("cableUseCColSend", 1),
  send3plus = extNum("cableUseCColSend3plus", 0),
  sendMute = extNum("cableUseCColSendMute", 0),
  sendMidi = extNum("cableUseCColSendMidi", 1),
  receive = extNum("cableUseCColReceive", 1),
  receive3plus = extNum("cableUseCColReceive3plus", 0),
  receiveMute = extNum("cableUseCColReceiveMute", 0),
  receiveMidi = extNum("cableUseCColReceiveMidi", 1)
}

msr = {
  showMaster = extNum("msrShowMaster", 1),
  showSend = extNum("msrShowSend", 1),
  showReceive = extNum("msrShowReceive", 1)
}

showLinks = extNum('showLinks', 1)
customColStrength = extVal('customColStrength', 10)
minimumCustomColLum = extVal('minimumCustomColLum', 33)
swatchSize = extVal('paletteSize', 3) -- the stored key keeps its old name so saved settings still load
showGradientColumn = extNum('showGradientColumn', 1)
selectedPaletteName = extVal('selectedPalette', nil)
useExtPicker = extNum('useExtPicker', 1)
toolbarCablePreviews = extNum('toolbarCablePreviews', 1)
maxRecentSendTargets = extVal('maxRecentSendTargets', 3)
maxPopularSends = extVal('maxPopularSends', 3)
allowMasterParentDrag = extNum('allowMasterParentDrag', 0)
startWithReaper = extNum('startWithReaper', 0)
allowCableMousewheel = extNum('allowCableMousewheel', 1)
cableStylingPage = extVal('cableStylingPage', 'send')
scriptBGbrightness = extVal('scriptBGbrightness', 100)
toolTipDelay = extVal('toolTipDelay', 0.8)
activePage = extVal('activePage', 'sends')
local requestedPage = reaper.GetExtState(sTitle, 'requestPage') -- one time page launch from a WT_GraphicalAnnex@* script
if requestedPage ~= '' then activePage.value = requestedPage; reaper.DeleteExtState(sTitle, 'requestPage', false) end
paintBoxTargetType = extVal('paintBoxTargetType', 'tracks')
wheelsTarget = extNum('wheelsTarget', 0)
notesColText = extNum('notesColText', 0)
notesParagraph = extNum('notesParagraph', 1)
noteStyle = extVal('noteStyle', 2)
noteSize = extVal('noteSize', 3)
noteType = extVal('noteType', 2)
folderZeroIndent = extNum('folderZeroIndent', 1)
folderColEnvs = extNum('folderColEnvs', 1) 
folderEnvDefCol = extCol("folderEnvDefCol", 8300544) 
folderColSendEnvs = extNum('folderColSendEnvs', 1)
envLaneEnvsName = extNum('envLaneEnvsName', 0)
deferDraggedFolderChanges = extNum('deferDraggedFolderChanges', 1)

foldersPrefs = {
  fpBgCol = extCol("fpBgCol", 8421504),
  fpUseThemeBgCol = extNum("fpUseThemeBgCol", 1),
  fpShowPinButton = extNum("fpShowPinButton", 1),
  fpShowHideButton = extNum("fpShowHideButton", 1),
  fpShowFreezeButton = extNum("fpShowFreezeButton", 1),
  fpShowSpacerButton = extNum("fpShowSpacerButton", 1),
  fpShowFLButton = extNum("fpShowFLButton", 1),
  fpShowLockHeightButton = extNum("fpShowLockHeightButton", 1),
  fpShowTrackLabel = extNum("fpShowTrackLabel", 0),
  }
  
envsPrefs = {
  epShowLaneButton = extNum("epShowLaneButton", 1),
  epShowHideButton = extNum("epShowHideButton", 1),
  epShowClearButton = extNum("epShowClearButton", 1),
  }
  

---------- VALS -----------

noteTypes = {
            {title='project', value='Project'},
            {title='item', value='Item'}
            }

if vIsDev==true then
  noteTypes = {
              {title='project', value='Project'},
              {title='track', value='Track'},
              {title='item', value='Item'}
              }
end  

cableColPresets = { {19,189,153}, {255,225,0}, {0,162,255}, {129,137,137}, {168,168,168}, {168,57,57}}

noteSizes = {
            {style=1, lineSpacing=10, paragraphSpacing=16},
            {style=1, lineSpacing=12, paragraphSpacing=20},
            {style=2, lineSpacing=12, paragraphSpacing=20},
            {style=2, lineSpacing=14, paragraphSpacing=24},
            {style=3, lineSpacing=14, paragraphSpacing=24},
            {style=3, lineSpacing=16, paragraphSpacing=28},
            {style=4, lineSpacing=16, paragraphSpacing=28},
            {style=4, lineSpacing=18, paragraphSpacing=32}
            }

noteStyles = {
            {title='Black', value='Black', bgCol={0,0,0,255}, textCol = {255,255,255}, img = nil, tile=nil, scrollBarBgCol=scriptBGcol, scrollBarImg='scrollbar_v_10px', divCol={80,80,80}},
            {title='Dark', value='Dark', bgCol='useThisCol', textCol = {255,255,255,220}, img = nil, tile=nil, scrollBarBgCol={0,0,0,75}, scrollBarImg='scrollbar_v_10px'},
            {title='Paper', value='Paper', bgCol=nil, textCol = {0,0,0,180}, img='texture_paper', tile=true, scrollBarBgCol={255,255,255,0}, scrollBarImg='scrollbar_v_10px_hollow'},
            {title='White', value='White', bgCol={255,255,255}, textCol = {0,0,0}, scrollBarBgCol={255,255,255,0}, scrollBarImg='scrollbar_v_10px_hollow'}
            }


---------- SCALING -----------

gfx.ext_retina = 1 

function scaleToDrawImg(name) -- append the scale suffix (_150 / _200) to an image name
  if scaleMult == 1.5 then return name..'_150' end
  if scaleMult == 2 then return name..'_200' end 
  return name
end


function setScale(scale)
  if scaleMult ~= nil and scaleMult ~= scale then flushImageBuffers() end -- the scale has changed so the image buggers will all be the wrong size
  scaleMult = scale
  if scaleMult == 1 then textScaleOffs = 0 end
  if scaleMult == 1.5 then textScaleOffs = 4 end
  if scaleMult == 2 then textScaleOffs = 8 end
  doArrange = true
  
  pixelScale = 1
  if OS:find("Win") == nil and OS ~= 'Other' then
    pixelScale = scaleMult -- because OSX pretends everything is 1x, use to convert returned measurements to actual pixels
  end
  
end

if scaleMult == nil then -- set initial scaleMult 
  local nScale = 1
  if gfx.ext_retina > 1.33 then nScale = 1.5 end
  if gfx.ext_retina > 1.66 then nScale = 2 end
  setScale(nScale)
  ext_retinaOld = gfx.ext_retina
end

function scaleDimension(el, dim, scale)
  local scaledProp = 'scaled' .. dim:sub(1,1):upper() .. dim:sub(2)
  el[scaledProp] = el[dim] * scale
end



  ---------- COLOURS -----------

function luminanceFromRGB(r, g, b) return math.sqrt(0.299 * r * r + 0.587 * g * g + 0.114 * b * b) end

function luminanceToRGB(r, g, b, targetLum) -- force RGB to the given luminance

  local thisLum = luminanceFromRGB(r, g, b) 
  if thisLum == 0 then r,g,b,thisLum = 1,1,1,1 end -- black causes a divide by zero, nudge it to prevent that

  local scale = targetLum / thisLum
  local newR, newG, newB, resultLum, i, continue = nil,nil,nil, nil, 0, true
  while continue and i<20 do -- keep increaing rgb until the luminance is more unwrong
    newR, newG, newB = math.Clamp(r*scale, 0, 255), math.Clamp(g*scale, 0, 255), math.Clamp(b*scale, 0, 255)
    resultLum = luminanceFromRGB(newR, newG, newB)
    if math.abs(resultLum - targetLum) <= 0.5 then  -- is that near enough to the chosen targetLum?
      continue = false -- yeah, near enough, stop here
    else 
      scale = scale * (targetLum / resultLum) -- still too dark, increase scale by the ratio of the difference and go again
      i = i+1
    end
  end
  
  return newR, newG, newB
end

function minCustomColLum(r, g, b)
  local currentLum = luminanceFromRGB(r, g, b) 
  local targetLum = minimumCustomColLum.value*2.55 -- minimumCustomColLum is a percentage, because humans
  if currentLum < targetLum then r,g,b = luminanceToRGB(r,g,b, targetLum) end -- fix custom color luminance if its too low
  return r,g,b
end

function getTrackCustomColor(track)
  if not reaper.ValidatePtr(track, 'MediaTrack*') then return nil end
  local trackCol = reaper.GetTrackColor(track)
  if trackCol == 0 then return nil end -- nope
  local r,g,b = reaper.ColorFromNative(trackCol)
  r,g,b = minCustomColLum(r, g, b)
  return {r,g,b}
end

function getUniqueCustomCols(maxCols) -- returns a table of the project's custom colours in track order, without repeats, to (optional) maxCols.
  local cols, seenCols = {}, {}
  local function addCol(nativeCol) -- add a native colour int, if it is set and hasn't been seen already
    if nativeCol == 0 or seenCols[nativeCol] then return end
    local r,g,b = reaper.ColorFromNative(nativeCol)
    cols[#cols+1] = {r,g,b}
    seenCols[nativeCol] = true -- this colour has now been seen
  end
  for i = 0, reaper.CountTracks(0) - 1 do
    if maxCols and #cols >= maxCols then break end
    local track = reaper.GetTrack(0, i)
    addCol(reaper.GetTrackColor(track))
    for j = 0, reaper.CountTrackMediaItems(track) - 1 do
      if maxCols and #cols >= maxCols then break end
      local item = reaper.GetTrackMediaItem(track, j)
      addCol(reaper.GetDisplayedMediaItemColor(item)) -- item col, else the track's
    end
  end
  for i = 0, reaper.GetNumRegionsOrMarkers(0) - 1 do
    if maxCols and #cols >= maxCols then break end
    local rmCol = math.floor(reaper.GetRegionOrMarkerInfo_Value(0, reaper.GetRegionOrMarker(0, i, ''), 'I_CUSTOMCOLOR'))
    addCol(rmCol)
  end
  return cols
end

function trackStripFillCol(track) -- returns scriptBGcol tinted by the track's custom colour, if present, at customColStrength
  local trackCol = getTrackCustomColor(track)
  if trackCol then return compositeCols(scriptBGcol, trackCol, customColStrength.value*0.01) end
  return scriptBGcol
end

function getItemCustomColor(item)
  local itemCol = reaper.GetDisplayedMediaItemColor(item)
  if itemCol == 0 then return nil end -- nope
  local r,g,b = reaper.ColorFromNative(itemCol)
  r,g,b = minCustomColLum(r, g, b)
  return {r,g,b}
end

function setCol(col)
  if col[1] and col[2] and col[3] then
    local r = col[1] / 255
    local g = col[2] / 255
    local b = col[3] / 255
    local a = 1
    if col[4] ~= nil then a = col[4] / 255 end
    gfx.set(r,g,b,a)
  else
    gfx.a = 1
  end
end

function paintRect(x, y, w, h, col, colB, deg) -- moved out of El:draw so rthat other things (i.e. dragWheel styling) can draw rects without them needsing to be a real Els.
  if not colB then setCol(col); gfx.rect(x, y, w, h, 1); return end
  local rDeg = (deg or 90) * math.pi / 180
  local a, b = col or {0,0,0,255}, colB
  local aAlpha, bAlpha = a[4] or 255, b[4] or 255
  local dr, dg, db, da = (b[1]-a[1])/255, (b[2]-a[2])/255, (b[3]-a[3])/255, (bAlpha-aAlpha)/255
  local drdx, drdy = math.cos(rDeg) * dr / w, math.sin(rDeg) * dr / h
  local dgdx, dgdy = math.cos(rDeg) * dg / w, math.sin(rDeg) * dg / h
  local dbdx, dbdy = math.cos(rDeg) * db / w, math.sin(rDeg) * db / h
  local dadx, dady = math.cos(rDeg) * da / w, math.sin(rDeg) * da / h
  gfx.gradrect(x, y, w, h,a[1]/255,a[2]/255,a[3]/255,aAlpha/255,drdx,dgdx,dbdx,dadx,drdy,dgdy,dbdy,dady)
end

scriptBGcol = {51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100)}

customColFlag = 0x1000000 -- I_CUSTOMCOLOR: "If you do not |0x1000000, then it will not be used, but will store the color"
customColMask = 0xFFFFFF -- used to keep the last six hex digits and kill the digit in front e.g. 0x13C6EF0 & 0xFFFFFF = 0x3C6EF0

function compositeCols(c1, c2, s)
  -- composite c2 over c1 with strength s (0-1). Ignores opacity in c1, c2.
  local r = (1-s)*c1[1] + s*c2[1]
  local g = (1-s)*c1[2] + s*c2[2]
  local b = (1-s)*c1[3] + s*c2[3]
  return {r,g,b}
end

function setAlpha(col, alpha)
  return {col[1], col[2], col[3], alpha}
end

-- procedural dropDown colours

local function bumpCol(base, bump)
    return {math.Clamp(base[1]+bump[1], 0, 255), math.Clamp(base[2]+bump[2], 0, 255), math.Clamp(base[3]+bump[3], 0, 255)}
  end

local baseOdd, baseEven, baseSel = {40,40,40}, {40,40,40}, {50,50,50}
local hoverBump, textBump, hoverTextBump = {5,5,5}, {100,100,100}, {180,180,180}
local selTextBump = {200,200,200}

dropStyle_1 = {h=30, text={style=3}, margin=8, col={50,90,50,0}, bgImg='dropdownBg',
      odd = {col=baseOdd, hoverCol=bumpCol(baseOdd, hoverBump), text={style=2, col=bumpCol(baseOdd, textBump)}, hoverText={style=3, col=bumpCol(baseOdd, hoverTextBump)}},
      even = {col=baseEven, hoverCol=bumpCol(baseEven, hoverBump), text={style=2, col=bumpCol(baseEven, textBump)}, hoverText={style=3, col=bumpCol(baseEven, hoverTextBump)}},
      sel = {col=baseSel, hoverCol=bumpCol(baseSel, hoverBump), text={style=3, col=bumpCol(baseSel, selTextBump)}, hoverText={style=3, col=bumpCol(baseSel, hoverTextBump)}}
    }
    
function RGBNotSame(c1, c2)
  --msg('comparing '..c1[1]..'  '..c2[1]..'  '..c1[2]..'  '..c2[2]..'  '..c1[3]..'  '..c2[3])
  if c1 and c2 and (c1[1]~=c2[1] or c1[2]~=c2[2] or c1[3]~=c2[3]) then return true end
end

function RGBtoHSB(r,g,b) -- rgb 0-255 
  local h, s = 0, 0
  r, g, b = r/255, g/255, b/255
  local minC, maxC = math.min(r,g,b), math.max(r,g,b)
  local delta = maxC - minC
  if maxC~=0 then s = delta/maxC end
  if delta~=0 then
    if maxC==r then h = ((g-b) / delta)%6
    elseif maxC==g then h = (b-r) / delta+2
    else h = (r-g) / delta+4
    end
    h = h*60
  end
  return h, s, maxC  -- hue 0-360, saturation 0-1, brightness 0-1
end

function HSBtoRGB(h,s,bright) -- hue 0-360, saturation 0-1, brightness 0-1
  if s == 0 then local v = math.floor(bright*255 + 0.5); return v, v, v end
  h = h%360
  local sec = math.floor(h/60) -- hue wheel sectors
  local f = h/60-sec 
  local p, q, t = bright*(1-s), bright*(1-(f*s)), bright*(1-((1-f)*s))
  local r,g,b
  if sec==0 then r,g,b = bright,t,p
  elseif sec==1 then r,g,b = q,bright,p
  elseif sec==2 then r,g,b = p,bright,t
  elseif sec==3 then r,g,b = p,q,bright
  elseif sec==4 then r,g,b = t,p,bright
  else r,g,b = bright,p,q
  end
  return math.floor(r*255+0.5), math.floor(g*255+0.5), math.floor(b*255+0.5)
end

function makeGradient(c1, c2, steps) -- returns a table of a proper HSB grad, split into steps
  local h1, s1, bright1 = RGBtoHSB(c1[1], c1[2], c1[3]) -- doing this in HSB 
  local h2, s2, bright2 = RGBtoHSB(c2[1], c2[2], c2[3])
  local a1, a2 = c1[4] or 255, c2[4] or 255 -- also blend alpha value, may look wrong sometimes
  local dh = h2 - h1 -- take the shortest path around the hue wheel
  if dh >  180 then dh = dh - 360 end
  if dh < -180 then dh = dh + 360 end
  local gradient = {}
  for i = 1, steps do
    local frac = (steps==1) and 0 or (i-1) / (steps-1)
    local h = (h1 + dh * frac) % 360
    local s = s1 + (s2-s1) * frac
    local bright = bright1 + (bright2-bright1) * frac
    local a = a1 + (a2-a1) * frac
    local r, g, b = HSBtoRGB(h, s, bright)
    gradient[i] = {r, g, b, math.floor(a + 0.5)}
  end
  return gradient
end



  ---------- TEXT -----------

textPadding = 6
  
  gfx.setfont(1, "Inter", 11)
  gfx.setfont(2, "Inter", 13)
  gfx.setfont(3, "Inter", 14)
  gfx.setfont(4, "Inter", 18)
  
  gfx.setfont(5, "Inter", 16)
  gfx.setfont(6, "Inter", 18)
  gfx.setfont(7, "Inter", 23)
  gfx.setfont(8, "Inter", 28)
  
  gfx.setfont(9, "Inter", 22)
  gfx.setfont(10, "Inter", 26)
  gfx.setfont(11, "Inter", 28)
  gfx.setfont(12, "Inter", 36)
  

function textVertical(str,x,y,w,h,align,chosenCol,style)
  
  imageRotationBuffer = buffIdx.vertText
  local S = math.max(h, w)
  local byOffset = math.floor((S - w) / 2)
  local destx = x - math.floor((S - w) / 2)
  local desty = y - math.floor((S - h) / 2)

  gfx.dest = imageRotationBuffer
  gfx.setimgdim(imageRotationBuffer, S, S)
  gfx.setfont(style or 1)
  setCol({0,0,0})
  gfx.x, gfx.y = 0, byOffset
  gfx.drawstr(str, align or 0, h, byOffset + w)
  gfx.muladdrect(0,0,S,S,0,0,0,(chosenCol[4] or 255)/255,chosenCol[1]/255,chosenCol[2]/255,chosenCol[3]/255,0)

  gfx.dest = drawTarget
  --gfx.blit(imageRotationBuffer, 1, 0, 0, 0, S, S, destx+101, desty, S, S) -- debug 
  gfx.blit(imageRotationBuffer, 1, math.pi/2, 0, 0, S, S, destx-1, desty, S, S)

  gfx.setimgdim(imageRotationBuffer, 0, 0)
end

function text(str,x,y,w,h,align,col,style,lineSpacing,vCenter,wrap, parentElement, paragraphSpacing, allowScrollbar, clipY, clipH)
  local lineSpace = (lineSpacing or 11)*scaleMult
  local paraSpace = paragraphSpacing and (paragraphSpacing*scaleMult) or lineSpace
  if notesParagraph==0 then paraSpace = lineSpace end -- this should probably be in the notes El, but meh boring
  setCol(col or {255,255,255})
  gfx.setfont(style or 1)
  local lines = nil
  if wrap == true then lines = textWrap(str,w)
  else
    lines = {}
    for s in string.gmatch(str or '', "([^#\r\n]+)") do -- split by # or newline characters
      table.insert(lines, s)
    end
  end
  
  if wrap == true and h then -- calculate if the text overflows, accounting for paragraph spacing
    local totalTextHeight = sumWrappedHeight(lines, lineSpace, paraSpace)
    if parentElement then

      parentElement.textOverflow = (totalTextHeight > h) and (totalTextHeight - h) or 0
      parentElement.textScrollableH = totalTextHeight + lineSpace
    end
  end
  
  if vCenter ~= false and #lines > 1 then y = y-lineSpace/2 end
   
  for k,v in ipairs(lines) do
    local lineStr = (type(v) == 'table') and v.line or v 
    if allowScrollbar~=true or (y>=clipY and y+lineSpace <= (clipY + clipH) and clipY and clipH) then -- if its not allowScrollbar, or it is but isn't clipped, draw the text
      if lineStr == '<hr>' then -- draw a horizontal line
        local lineY = y + math.floor(lineSpace/2)
        gfx.line(x, lineY, x + (w or 100), lineY)
      else
        gfx.x, gfx.y = x,y
        gfx.drawstr(lineStr,align or 0,x+(w or 0),y+(h or 0))
      end
    end
    
    local useSpace = lineSpace
    if type(v) == 'table' and v.endsWithNewline and paraSpace then -- then its the lst line of a wrapped paragraph
      useSpace = paraSpace
    end
    y = y + useSpace -- bump y for the next line
    
  end
end

function textWrap(str,w) -- returns array of wrapped lines with metadata about newlines

  local function chars(s) return utf8.len(s) or #s end -- character count; bytes if s isn't valid UTF-8
  local function cut(s, k) -- split s after its first k characters, so a multi-byte character is never cut in half
    local b = utf8.len(s) and (utf8.offset(s, k+1) or #s+1) - 1 or k
    return s:sub(1, b), s:sub(b+1)
  end
  local function hyphenFor(piece) -- the hyphen for a broken word, but none after CJK (codepoint U+2E80 and up), which breaks between any two characters without one
    if utf8.len(piece) and utf8.codepoint(piece, utf8.offset(piece, -1)) >= 0x2E80 then return "" end
    return "-"
  end

  local wrappedLines = {}
  local lines = {}
  for line in str:gmatch("([^\r\n]*)[\r\n]?") do
    if line ~= "" or #lines == 0 then table.insert(lines, line) end -- split by newline characters
  end
  
  for lineIdx, line in ipairs(lines) do -- treat each line as a paragraph and wrap it
    local curlen, curline, last_sspace = 0, "", false
    local linesFromThisParagraph = {}
    
    for s in line:gmatch("([^%s-/]*[-/]* ?)") do -- iterate through line by complete words
      local sspace = false -- set if space was the delimiter
      if s:match(' $') then
        sspace = true
        s = s:sub(1,-2)
      end
      local measure_s = s
      if curlen ~= 0 and last_sspace == true then
        measure_s = " " .. measure_s
      end
      last_sspace = sspace

      local length = gfx.measurestr(measure_s)
      if length > w then
        if curline ~= "" then
          table.insert(linesFromThisParagraph, curline)
          curline = ""
        end
        curlen = 0
        measure_s, length = s, gfx.measurestr(s) -- the line was just flushed, so drop the leading space
        while w>0 and  length>w and chars(measure_s)>1 do -- split up a long word, decimating measure_s as we go.
          local lo, hi, k = 1, chars(measure_s) - 1, 1 -- binary search for the longest prefix that fits with its hyphen; 1 character (no hyphen) if none does
          while lo <= hi do
            local mid = (lo + hi) // 2
            local p = (cut(measure_s, mid))
            if gfx.measurestr(p .. hyphenFor(p)) <= w then k, lo = mid, mid + 1 else hi = mid - 1 end
          end
          local piece, remainder = cut(measure_s, k)
          table.insert(linesFromThisParagraph, k > 1 and piece .. hyphenFor(piece) or piece)
          measure_s = remainder
          length = gfx.measurestr(measure_s)
        end
      end
      if measure_s ~= "" then
        if curlen == 0 or curlen + length <= w then
          curline = curline .. measure_s
          curlen = curlen + length
        else -- word would not fit, add without leading space and remeasure
          table.insert(linesFromThisParagraph, curline)
          curline = s
          curlen = gfx.measurestr(s)
        end
      end
    end
    
    if curline ~= "" then table.insert(linesFromThisParagraph, curline) -- the final line of the paragraph
    elseif line == "" then table.insert(linesFromThisParagraph, "") -- an intentional empty line
    end
    
    for i, wrappedLine in ipairs(linesFromThisParagraph) do -- iterate the paragraph to fill the final wrappedLines table, with the ending newLines flagged
      local endsWithNewline = (i == #linesFromThisParagraph) and (lineIdx < #lines)
      table.insert(wrappedLines, {line=wrappedLine, endsWithNewline=endsWithNewline})
    end
  end
  
  return wrappedLines
end

function sumWrappedHeight(wrappedLines, lineSpace, paraSpace) -- total height of the wrapped lines
  local totalH = 0
  for i, lineData in ipairs(wrappedLines) do
    totalH = totalH + (lineData.endsWithNewline and paraSpace or lineSpace)
  end
  return totalH
end



  --------- IMAGES ----------


 
-- Buffers 1+ are matched indexes with the drawBlock that uses them  
buffIdx = { -- registry of indexes of fixed buffers for assorted stuff; add future fixed buffers here
  imgOffset     = 200,  -- image buffers start here (range, grows upward)
  trackNoteLo   = 800,  -- track notes all have their own little buffer, starts here...
  trackNoteHi   = 999,  -- ...to maximum here
  resizeBand    = 20, -- the middle band of 3-slice resizing
  dirtyZone     = 22, -- the dirtyZone scratch buffer
  vertText      = 23, -- to do text rotation to vertical
  colIImgMask   = 24, -- for when using an image to mask a solid colour
  contentTileLo = 30, -- additional tiled buffers for when the content block is too tall for a single buffer, starts here...
  contentTileHi = 49, -- ...to maximum here
}

bufferPinkValues ={}
drawTarget = -1 -- if in doubt, draw to screen


function loadImage(idx, name)
  
  local i = idx 
  if i then
    local str = slashFix(script_path.."/WT_GraphicalAnnex_Images/"..name..".png")
    if gfx.loadimg(i, str) == -1 then 
      msg(str.." not found")
    end
  end
  
  -- look for pink
  gfx.dest = idx
  gfx.x,gfx.y = 0,0
  if isPixelPink(gfx.getpixel()) then --top left is pink
    local bufW,bufH = gfx.getimgdim(idx)
    gfx.x,gfx.y = bufW-1,bufH-1
    if isPixelPink(gfx.getpixel()) then --bottom right also pink
      local tx, ly, bx, ry = 0,0,0,0
      
      gfx.x,gfx.y = 0,0 
      while isPixelPink(gfx.getpixel()) do
        tx = math.floor(gfx.x+1)
        gfx.x = gfx.x+1
      end
      
      gfx.x,gfx.y = 0,0
      while isPixelPink(gfx.getpixel()) do
        ly = math.floor(gfx.y+1)
        gfx.y = gfx.y+1
      end
      
      gfx.x,gfx.y = bufW-1,bufH-1 
      while isPixelPink(gfx.getpixel()) do
        bx = math.floor(bufW - gfx.x)
        gfx.x = gfx.x-1
      end
      
      gfx.x,gfx.y = bufW-1,bufH-1 
      while isPixelPink(gfx.getpixel()) do
        ry = math.floor(bufH - gfx.y)
        gfx.y = gfx.y-1
      end
      
      --reaper.ShowConsoleMsg(name..' top x pink = '..tx..', left y pink = '..ly..', bottom x pink = '..bx..', right y pink = '..ry..'\n')
      bufferPinkValues[idx] = {tx=tx, ly=ly, bx=bx, ry=ry} -- apparently lua understands this, nice
      
    end
  end
  gfx.dest = drawTarget -- reset that
  
end

function isPixelPink(r,g,b) 
  if (r==1 and g==0 and b==1) or (r==1 and g==1 and b==0) then -- yellow is also pink. The world's a weird place.
    return true 
  else return false 
  end 
end

function flushImageBuffers()
  for img, buf in pairs(imageIndex) do
    gfx.setimgdim(buf, 0, 0) -- clear the buffer
    bufferPinkValues[buf] = nil -- forget any pink data keyed to that buffer number (it may get reused by a different image)
  end
  imageIndex = {}
end

function getImage(img)
  if imageIndex == nil then imageIndex = {} end
  for i,v in pairs(imageIndex) do
    if i==img then return v end -- has a buffer, return it
  end
  
  local buf, i = nil, buffIdx.imgOffset
  while buf == nil do -- does not have a buffer, find the next empty one...
    if i >= buffIdx.trackNoteLo then error('getImage ran out of image buffers ('..buffIdx.imgOffset..' to '..(buffIdx.trackNoteLo-1)..') loading '..tostring(img)) end -- fail loudly
    local h,w = gfx.getimgdim(i)
    if h==0 and w==0 then buf=i end
    i = i+1
  end
  imageIndex[img] = buf -- ...and assign it
  --msg('image: '..img..' to '..buf)
  loadImage(buf, img)  
  return buf
end


function pinkBlit(img, srcx, srcy, destx, desty, tx, ly, bx, ry, unstretchedC2W, unstretchedR2H, stretchedC2W, stretchedR2H, imageTile, buffer, bufferPreexists, bufferTop, bufferH) 
  -- bufferTop, bufferH are optional direct values for the buffer's height and desty
  
  if imageTile == true and ((stretchedC2W>unstretchedC2W) or (stretchedR2H>unstretchedR2H)) then -- will not directly pinkBlit, it will recursively pinkBlit a grid of tiles
    
    if buffer and not bufferPreexists then 
      gfx.dest = buffer
      gfx.setimgdim(buffer, tx+bx+stretchedC2W-2, bufferH or (ly+ry+stretchedR2H-2)) -- create the buffer for this mask.
      destx, desty = 0, -(bufferTop or 0)
    end

    local tileW, tileH = tx + unstretchedC2W + bx - 2, ly + unstretchedR2H + ry - 2 --size of one full tile
    local numTilesX, numTilesY = math.floor(stretchedC2W / tileW), math.floor(stretchedR2H / tileH) -- how many full tiles will fit?
    local remainderW, remainderH = stretchedC2W - (numTilesX * tileW), stretchedR2H - (numTilesY * tileH) -- the remainder bits

    for row = 0, numTilesY - 1 do -- draw the grid of full unsullied tiles with direct blit (no pink stretching)
      for col = 0, numTilesX - 1 do
        gfx.blit(img, 1, 0, srcx + 1, srcy + 1, tileW, tileH, destx + (col * tileW), desty + (row * tileH), tileW, tileH)
      end
    end
    
    if remainderW > 0 then -- draw the right edge column with pink stretching
      for row = 0, numTilesY - 1 do 
        pinkBlit(img, srcx, srcy, destx + (numTilesX * tileW), desty + (row * tileH), tx, ly, bx, ry, unstretchedC2W, unstretchedR2H, remainderW, unstretchedR2H, false, buffer, true)
      end
    end
    if remainderH > 0 then -- draw the bottom edge row with pink stretching
      for col = 0, numTilesX - 1 do 
        pinkBlit(img, srcx, srcy, destx + (col * tileW), desty + (numTilesY * tileH), tx, ly, bx, ry, unstretchedC2W, unstretchedR2H, unstretchedC2W, remainderH, false, buffer, true)
      end
    end
    if remainderW > 0 and remainderH > 0 then -- draw the bottom right corner tile with pink stretching
      pinkBlit(img, srcx, srcy, destx + (numTilesX * tileW), desty + (numTilesY * tileH), tx, ly, bx, ry, unstretchedC2W, unstretchedR2H, remainderW, remainderH, false, buffer, true)
    end
    
    return
    
  else
  
    -- stretching pinkBlit --
    
    if not bufferPreexists then
      if buffer then 
        gfx.setimgdim(buffer, tx+bx+stretchedC2W-2, bufferH or (ly+ry+stretchedR2H-2)) -- create the buffer for this mask.
        gfx.dest = buffer
        destx, desty = 0, -(bufferTop or 0)
      end
    end
    
    gfx.blit(img, 1, 0, srcx +1, srcy +1, tx-1, ly-1, destx, desty, tx-1, ly-1)
    gfx.blit(img, 1, 0, srcx +tx, srcy +1, unstretchedC2W, ly-1, destx+tx-1, desty, stretchedC2W, ly-1)
    gfx.blit(img, 1, 0, srcx +tx +unstretchedC2W, srcy +1, bx-1, ly-1, destx+tx-1+stretchedC2W, desty, bx-1, ly-1)
    
    gfx.blit(img, 1, 0, srcx+1, ly, tx-1, unstretchedR2H, destx, desty+ly-1, tx-1, stretchedR2H)
    gfx.blit(img, 1, 0, srcx +tx, ly, unstretchedC2W, unstretchedR2H, destx+tx-1, desty+ly-1, stretchedC2W, stretchedR2H)
    gfx.blit(img, 1, 0, srcx +tx +unstretchedC2W, ly, bx-1, unstretchedR2H, destx+tx-1+stretchedC2W, desty+ly-1, bx-1, stretchedR2H)
    
    gfx.blit(img, 1, 0, srcx+1, ly +unstretchedR2H, tx-1, ry-1, destx, desty+ly-1+stretchedR2H, tx-1, ry-1)
    gfx.blit(img, 1, 0, srcx +tx, ly +unstretchedR2H, unstretchedC2W, ry-1, destx+tx-1, desty+ly-1+stretchedR2H, stretchedC2W, ry-1)
    gfx.blit(img, 1, 0, srcx +tx +unstretchedC2W, ly +unstretchedR2H, bx-1, ry-1, destx+tx-1+stretchedC2W, desty+ly-1+stretchedR2H, bx-1, ry-1)
    
  end
  
end


function findBiggestFlowY(el)
  local previousElBiggestY = 0
  if el.flowEl then -- recursively run this while this flow element has its own flow element
    previousElBiggestY = findBiggestFlowY(el.flowEl) or 0 
  end
  local eY, eH = (el.arrY or el.y), (el.arrH or el.h)
  if previousElBiggestY > (eY + eH) then
    return previousElBiggestY
    else return eY + eH
  end
end

function fitParentToFlow(el, padding) -- call from the last flow child's onArrange, sizes its parent's height to enclose the deepest flow y
  local pad = (padding and padding*scaleMult) or el.parent.scaledYInnerPadding or el.parent.scaledInnerPadding or 0
  local newH = findBiggestFlowY(el) - (el.parent.arrY or 0) + pad
  if newH > 0 and newH ~= el.parent.arrH then
    el.parent:addToDirtyZone() -- dirty where it was...
    el.parent.scaledH, el.parent.arrH = newH, newH
    el.parent:addToDirtyZone() -- ...and where it is now
    doArrange = true -- stuff has moved
  end
end

function getTrackYPos(track) -- returns the track's y position, measured from the top edge, in actual scaled Pixels 
  local _, screentoclientY = gfx.screentoclient(0,0)
  if reaper.ValidatePtr(track, 'MediaTrack*')==true then
    if OS:find("Win") == nil and OS ~= 'Other' then -- then OSX, count screen y backwards
      return (screentoclientY - reaper.GetMediaTrackInfo_Value(track, "I_TCPSCREENY")) * pixelScale
    else
      return reaper.GetMediaTrackInfo_Value(track, "I_TCPSCREENY")
    end
  end
end

function getTrackScreenY(track) -- returns the track's y position, in screen space coordinates, OS adjusted
  local y = getTrackYPos(track)
  if y == nil then return nil end
  if not (OS:find("Win")==nil and OS~='Other') then -- Win/Other: add client offset
    local _, sc = gfx.screentoclient(0,0)
    y = y + sc
  end
  return y
end


function toEdge(self,edge,weight) -- sets an edge to another element's edge. Called by el:arrange()
  local weight  = weight or 1
  if edge == 'left' then -- my left edge
     if self.l[3] == 'left' then msg('left toEdge left is redundant') end
     if self.l[3] == 'right' then return (((self.l[2].arrX or self.l[2].x) + (self.l[2].arrW or self.l[2].w)) * weight) + self.arrX end
     if self.l[3] == 'parentRight' then return math.floor((self.parent.arrW or self.parent.w) * weight) + self.arrX end
   end
   if edge == 'top' then -- my top edge
     if self.t[3] == 'top' then return self.t[2].arrY + self.y end
     if self.t[3] == 'bottom' then return (((self.t[2].arrY or self.t[2].y) + (self.t[2].arrH or self.t[2].h)) * weight) - self.arrH end
     if self.t[3] == 'parentBottom' then return math.floor((self.parent.arrH or self.parent.h) * weight) + self.arrY end
   end
   if edge == 'right' then -- my right edge
     if self.r[3] == 'left' then msg('right toEdge left not available') end
     if self.r[3] == 'right' then return (((self.r[2].arrX or self.r[2].x) + (self.r[2].arrW or self.r[2].w)) * weight) - self.arrX + self.arrW end
   end
   if edge == 'bottom' then -- my bottom edge
     if self.b[3] == 'top' then msg('bottom toEdge top not available') end
     if self.b[3] == 'bottom' then return (((self.b[2].arrY or self.b[2].y) + (self.b[2].arrH or self.b[2].h)) * weight) - self.arrY + self.arrH end
   end
end


function toCenter(self,edge) -- sets my center to another element's center. Called by el:arrange()
  if edge == 'centerV' then -- my vertical center
    if self.cV[3] == 'centerV' then return toNearestPixel(((self.cV[2].arrY or self.cV[2].y) + (self.cV[2].arrH or self.cV[2].h)/2) - (self.arrH or 0)/2) end
  elseif edge == 'centerH' then -- my horizontal center
    if self.cH[3] == 'centerH' then return toNearestPixel(((self.cH[2].arrX or self.cH[2].x) + (self.cH[2].arrW or self.cH[2].w)/2) - (self.arrW or 0)/2) end
  end
end



 ---------- COL PICKER -----------

extPickerSection = 'WT Graphical Annex ColPick' -- the reaper-extstate.ini section that the custom colPicker uses. Going to temporarily use it to talk to the colPicker.
extPickerOnOK = nil -- checked in runloop

function colsToStr(cols) -- {r,g,b} table to {r,g,b},{r,g,b}... string
  local t = {}
  for i, c in ipairs(cols) do t[i] = '{'..c[1]..','..c[2]..','..c[3]..'}' end
  return table.concat(t, ',')
end

function strToCols(str) -- {r,g,b},{r,g,b}... string to {r,g,b} table
  local cols = {}
  for r,g,b in str:gmatch('{%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*}') do cols[#cols+1] = {tonumber(r), tonumber(g), tonumber(b)} end
  return cols
end

function openExtPicker() -- colPicker.lua in the image fodler
  local path = slashFix(script_path..'/WT_GraphicalAnnex_Images/ColPicker.lua')
  local cmdID = reaper.AddRemoveReaScript(true, 0, path, true)
  if cmdID == 0 then reaper.ShowMessageBox('error opening '..path, sTitle, 0); extPickerOnOK = nil; return end
  reaper.Main_OnCommand(cmdID, 0)
end

function requestExtPick(existingCol, onOK)
  if extPickerOnOK then return end -- no; colPick is already open
  extPickerOnOK = onOK -- onOK is the function to run when the colour comes back
  reaper.DeleteExtState(extPickerSection, 'result', false); reaper.DeleteExtState(extPickerSection, 'start', false)
  if existingCol then reaper.SetExtState(extPickerSection, 'start', reaper.ColorToNative(existingCol[1], existingCol[2], existingCol[3]), false) end
  reaper.SetExtState(extPickerSection, 'userPalette', colsToStr(userPaletteCols or {}), false) -- share the current User Palette
  deferAction(openExtPicker) -- needs to be deferred from the runloop input stuff, so focus can leave to the external colPicker script
end

function chooseCol(existingCol, onOK) -- onOK is the function of what to do with the returned col
  if useExtPicker == 1 then requestExtPick(existingCol, onOK) -- use the custom picker
  else -- else use Reaper's picker
    local retval, col = reaper.GR_SelectColor()
    if retval == 1 then onOK(col); doPopulate = true end
  end
end



 ---------- CURSORS -----------

-- AI written base64 encoder
local b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function base64_encode(data)
  return ((data:gsub('.', function(x)
    local r, byte = '', x:byte()
    for i = 8, 1, -1 do r = r .. (byte % 2^i - byte % 2^(i-1) > 0 and '1' or '0') end
    return r
  end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
    if #x < 6 then return '' end
    local c = 0
    for i = 1, 6 do c = c + (x:sub(i,i) == '1' and 2^(6-i) or 0) end
    return b64chars:sub(c+1, c+1)
  end) .. ({ '', '==', '=' })[#data % 3 + 1])
end


function loadCur(name)
  local str = slashFix(script_path.."/WT_GraphicalAnnex_Images/"..name..".cur")
  local f = io.open(str, "rb")
  if not f then reaper.ShowMessageBox("file open failed : "..name..'.cur', sTitle, 0);  return end
  local data = f:read("a")
  return 'base64:'..base64_encode(data) 
end

jackDownRight = loadCur('plug_downRight')
jackDownLeft = loadCur('plug_downLeft')
curScissors = loadCur('scissors')
curEyedropper = loadCur('eyedropper')
curEyedropperFilled = loadCur('eyedropper_filled')
curIbeam, curUpDown, curLeftRight = 32513, 32645, 32644 -- the Windows IDC_IBEAM, IDC_SIZENS and IDC_SIZEWE cursors
curArrow = 32512

function applyCursor(cur, el)
  if cursorOverride then cur = cursorOverride(el) end -- so elements can have special cursor behaviour. Used by armed eyedropper.
  cur = cur or curArrow
  if type(cur)=='string' then gfx.setcursor(0, cur) -- a named custom cursor from loadCur
  else gfx.setcursor(cur) -- a cursor ID number
  end
end




 ---------- REAPERTHEME INTERACIONS ----------

themes_path = reaper.GetResourcePath() .. "/ColorThemes"

function getCurrentTheme()
  local reaperLastTheme = string.match(string.match((reaper.GetLastColorThemeFile() or 'none'), '[^\\/]*$'),'(.*)%..*$') 
  if reaperLastTheme and ((reaper.file_exists(themes_path..'/'..reaperLastTheme..'.ReaperThemeZip')==true) or (reaper.file_exists(themes_path..'/'..reaperLastTheme..'.ReaperTheme')==true)) then 
    return reaperLastTheme
  else return ''
  end
end

function switchTheme(thisTheme)
  reaper.OpenColorThemeFile(themes_path..'/'..thisTheme)
  indexParams()
end 

function indexParams()
  paramsIdx ={['A']={},['B']={},['C']={},['global']={}}
  local i=0
  while reaper.ThemeLayout_GetParameter(i) ~= nil do
    local tmp,desc = reaper.ThemeLayout_GetParameter(i)
    if string.sub(desc, 1, 6) == 'Layout' then
      local layout, paramDesc = string.sub(desc, 8, 8), string.sub(desc, 12)
      if paramsIdx[layout] ~= nil then paramsIdx[layout][paramDesc] = i end
    else paramsIdx.global[desc] = i end
    i = i+1
  end
  return true
end

indexParams()

function paramIdxGet(param)
  if param == nil then return 10000 end -- if you're going to send nonsense, send it somewhere harmless
  if paramsIdx.global[param] then return paramsIdx.global[param] 
  else
    if activeLayout==nil then activeLayout = 'A' end
    if paramsIdx[activeLayout][param] then return paramsIdx[activeLayout][param] 
    else return -1 
    end
    --reaper.ShowConsoleMsg('paramIdxGet activeLayout '..activeLayout..' param '..param..' = '..paramsIdx[activeLayout][param]..'\n')
  end
end

function paramSet(p,v)
  --msg('set parameter '..p..' to '..v)
  reaper.ThemeLayout_SetParameter(p, math.tointeger(v) or 0, true)
  reaper.ThemeLayout_RefreshAll()
end

function getTcpBgCol()
  if string.sub(themeTitle,1,11)=='Default_7.0' and foldersPrefs and foldersPrefs.fpUseThemeBgCol and foldersPrefs.fpUseThemeBgCol==1 then
    local paramIdx = paramIdxGet('TCP background colour')
    local _,_,vr = reaper.ThemeLayout_GetParameter(paramIdx)
    local _,_,vg = reaper.ThemeLayout_GetParameter(paramIdx+1)
    local _,_,vb = reaper.ThemeLayout_GetParameter(paramIdx+2)
    tcpBgCol = {vr, vg, vb}
  else tcpBgCol = nil
  end
end


function appendToFunc(existing, extra) -- add extra gubbins to an existing function, e.g local onDrag needing to do work AND graphics changes. Bit hacky, ruins returns.
  if not existing then return extra end
  return function(...) existing(...) extra(...) end
end




---------- ELEMENTS ----------


els = {}
drawBlockBoundsEls = {} -- a table of pointers to els that define drawBlock bounds. Indexed same as the drawBlocks themselves.
drawBlockIndex = { 
  base           = 1, -- default
  content        = 2, -- scrolling track / notes / settings content area
  scrollbar      = 3, -- settings page scrollbar
  pinned         = 4, -- pinned tracks (fixed screenY)
  paintPanel     = 5, -- paint box left side scrolling panel
  fixedContent   = 6, -- a full window block for page furniture that sits over the scrolling content and the pinned tracks, but under the toolbar and dropDown blocks
  toolbar        = 7, -- toolbar
  dropDown       = 8, -- dropdown menus
  overlayImg     = 9, -- a directDraw block: images that draw directly from their image buffer so their premultiplied alphas don't get double applied
  overlayContent = 10 -- a full window block, hopefully that's okay because you're not going to be scrollinhg this stuff. The place for normally drawn stuff that goes over block 9, e.g. floatPanel and linksPanel
}
directDrawBlocks = { [drawBlockIndex.overlayImg] = true } -- these special blocks have their elements are blitted straight to the screen, not a buffer. These are by nature full window as well.
fullWindowBlocks = { [drawBlockIndex.overlayContent] = true, [drawBlockIndex.fixedContent] = true } -- blocks whose region is always the whole window not a bounds element, when blockXYWH is asked it'll just return gfx.w/gfx.h


function adoptChild(parent, child)
  if parent.children then parent.children[#parent.children + 1] = child
  else parent.children = {child}
  end
end

function AddEl(o)
  
  o.drawBlock = o.drawBlock or (o.parent and o.parent.drawBlock) or drawBlockIndex.base -- your assigned drawBlock, or your parent's drawBlock, or the base block
  if o.parent then adoptChild(o.parent, o) end 
  if not els[o.drawBlock] then els[o.drawBlock] = {} end -- create this block's element list if it doesn't exist yet
  els[o.drawBlock][#els[o.drawBlock] + 1] = o

  if o.mouseOver==nil then
    o.mouseOver = function(self)
      if o.onMouseOver then o:onMouseOver() end
      if o.img and o.iType==3 and o.iFrame~=1 then
        self.iFrame=1; self:addToDirtyZone()
      end
      if o.mouseOverCursor or cursorOverride then applyCursor(o.mouseOverCursor, o) end
      if o.mouseOverCol and o.col ~= o.mouseOverCol then
        o.baseCol = o.col -- store to restore
        o.col = o.mouseOverCol
        self:addToDirtyZone()
      end
      if o.text and o.text.mouseOverCol and o.text.col ~= o.text.mouseOverCol then
        o.text.baseCol = o.text.col -- store to restore
        o.text.col = o.text.mouseOverCol
        self:addToDirtyZone()
      end
    end
  end

  if o.showTooltip~=nil then o.showTooltip(o) 
  else o.showTooltip = function(self)
      if o.toolTip ~= nil then
        if addTimer(self,'toolTip',toolTipDelay.value) == true then
          if self.onTimerComplete == nil then self.onTimerComplete = {} end
          self.onTimerComplete.toolTip = function()
            local mouseX, mouseY = reaper.GetMousePosition()
            reaper.TrackCtl_SetToolTip(self.toolTip, mouseX + (12*scaleMult), mouseY + (16*scaleMult), false)
          end
        end
      end
    end
  end
  
  if o.mouseAway~=nil then o.mouseAway(o) 
  else o.mouseAway = function(self)
    if o.onMouseAway then o:onMouseAway() end
    if o.img and o.iType==3 and o.iFrame~=0 then
      o.iFrame=0
      o:addToDirtyZone()
    end
    if o.mouseOverCursor or cursorOverride then applyCursor() end  -- default cursor
    if o.mouseOverCol and o.col == o.mouseOverCol then
      o.col = o.baseCol
      self:addToDirtyZone()
    end
    if o.text and o.text.mouseOverCol and o.text.col == o.text.mouseOverCol then
      o.text.col = o.text.baseCol
      self:addToDirtyZone()
    end
    --msg('mouseAway')
    reaper.TrackCtl_SetToolTip('',0,0,true)
    if self.toolTip ~= nil then removeTimer(o,'toolTip') end
  end
    
  end
  
  if o.mouseDown~=nil then o.mouseDown(o) 
  else o.mouseDown = function(self, mods)
      if o.img and o.iType==3 then 
        self.iFrame=2
        self:addToDirtyZone()
      end
      if mouseCapOld == 0 and o.onMouseDown then o.onMouseDown(o, mods) end
      if o.onDrag then
        dX, dY = mouseDrag(self)
        o.onDrag(dX, dY, self)
      end
    end
  end
  if o.mouseUp~=nil then o.mouseUp(o) 
  else o.mouseUp = function(self)
  if o.mouseOverCursor or cursorOverride then applyCursor() end  -- default cursor
    --msg('mouseUp '..(self.arrX or self.x or 'nope'))
    end
  end
  if o.mouseWheel~=nil then o.mouseWheel(o) 
  else o.mouseWheel = function(self)
    --msg('mouseUp '..(self.arrX or self.x or 'nope'))
    end
  end
  
  o.scaleDimensions = function()
    if o.x then scaleDimension(o, 'x', scaleMult) end
    if o.y then scaleDimension(o, 'y', scaleMult) end
    if o.w then scaleDimension(o, 'w', scaleMult) end
    if o.h then scaleDimension(o, 'h', scaleMult) end
    if o.innerPadding then scaleDimension(o, 'innerPadding', scaleMult) end
    if o.xInnerPadding then scaleDimension(o, 'xInnerPadding', scaleMult) end
    if o.yInnerPadding then scaleDimension(o, 'yInnerPadding', scaleMult) end
  end
  
  o:scaleDimensions()
  
  if o.valueDependants then -- go to any valueDependants and add this El to their valueDependantOf
    for i, dependant in ipairs(o.valueDependants) do
      if not dependant.valueDependantOf then dependant.valueDependantOf = {} end
      table.insert(dependant.valueDependantOf, {el=o})
    end
  end
  
  if o.valueDependantOf then -- conversely, if this El has valueDependantOf set, add it to those El's valueDependants
    for i, dependantOf in ipairs(o.valueDependantOf) do
      if not dependantOf.valueDependants then dependantOf.valueDependants = {} end
      table.insert(dependantOf.valueDependants, {el=o})
    end
  end
  
  o.pendingDirtyZone = true  -- a flag to tell the dirtyZone builder to include this new element on its fist pass

  o.updateValueDependants = function(self)
    if self.valueDependants then
      for i, dependant in ipairs(self.valueDependants) do
        if not dependant.disregard and dependant.el.onValueChange then
          dependant.el:onValueChange() -- onValueChange all my valueDependants, except any marked to disregard
        end
      end
      for i, dependant in ipairs(self.valueDependants) do dependant.disregard = nil end --all done now, so clear any disregard marks
    end
  end

end

  --------- DRAW BLOCKS & TILING ----------

function blockXYWH(b) -- return the xywh of a drawBlock
  if fullWindowBlocks[b] then return 0, 0, gfx.w, gfx.h end -- block always spans the whole window; no bounds element needed
  local be = drawBlockBoundsEls[b] -- an element that has been intentionaly set to defines the bounds of this block
  if be then -- yes there's a bounds el, use it
    if be.arrW and be.arrW>0 then return be.arrX or 0, be.arrY or 0, be.arrW, be.arrH or gfx.h
    else return 0, 0, 0, 0 -- bounds el is set but not yet arranged, return zeros
    end
  else -- no el is *defined* as boundsEl, but the block may contain candidates for the job, e.g. a dropDown rect 
    for i, el in ipairs(els[b]) do
      if el.boundElCandidate and el.offStage~=true and el.arrW and el.arrW>0 then -- its a candidate, its not offStage, its been arranged, that's the chap
        return el.arrX or 0, (el.arrY or 0)+(el.scrollParentY and el.scrollParentY.scrollY or 0), el.arrW, el.arrH or gfx.h
      end
    end
    return 0,0,0,0 -- nothing qualified
  end
end

drawingScrollBuffer = false -- true while drawing a drawingScrollBuffer block's elements into its big content buffer
                            -- maybe eradicate in future if all scrolling blocks become drawingScrollBuffer elements

function scrollBufferContentH(db) -- return scrollContentH, which is the total content height of a scrollBuffer block , or nil
  local be = drawBlockBoundsEls[db] -- the drawBlock's bounds element
  if be and be.isScrollbarParentY and be.scrollContentH and be.arrH and be.scrollContentH > be.arrH then return be.scrollContentH end
  return nil
end

function blockScrollY(db) -- the current scroll offset of a scrollBuffer block is stored as scrollY in its bounds element
  if drawBlockBoundsEls[db] and drawBlockBoundsEls[db].isScrollbarParentY then return drawBlockBoundsEls[db].scrollY or 0 else return 0 end
end

function eachDrawBlockInOrder() -- iterate els drawBlocks in order, but tolerating gaps. Maybe do a block organiser in future to avoid this.
  local maxDb = 0
  for db in pairs(els) do if db>maxDb then maxDb=db end end -- find the highest indexed extant drawBlock
  local db=0 -- going to index them again, now knowing maxDb
  return function()
    while db < maxDb do
      db = db + 1
      if els[db] then return db, els[db] end
    end
  end
end

function XYWHtoMinMaxRect(x, y, w, h) return {xMin=x, yMin=y, xMax=x+w, yMax=y+h} end -- convert x,y,w,h into a min/max rect
function MinMaxRectToXYWH(r) return r.xMin, r.yMin, r.xMax-r.xMin, r.yMax-r.yMin end-- convert a min/max rect to x,y,w,h

function expandRectToInclude(r, x, y, w, h) -- expand a min/max rect to include the bounds of a given xywh rect. Used constantly in El:addToDirtyZone.
  if r.xMin==nil or r.xMin>x     then r.xMin=x   end
  if r.yMin==nil or r.yMin>y     then r.yMin=y   end
  if r.xMax==nil or r.xMax<(x+w) then r.xMax=x+w end
  if r.yMax==nil or r.yMax<(y+h) then r.yMax=y+h end
  return r
end

function rectIntersection(a, b) -- return a min/max rect that is the intrsection/overlap of two min/max rects, or nil if they don;t
  local xMin, yMin = math.max(a.xMin, b.xMin), math.max(a.yMin, b.yMin)
  local xMax, yMax = math.min(a.xMax, b.xMax), math.min(a.yMax, b.yMax)
  if xMax>xMin and yMax>yMin then return {xMin=xMin, yMin=yMin, xMax=xMax, yMax=yMax} end
  return nil -- else nope, they don't
end

function wholeBlockRect(b) -- the full draw MinMax rect of a drawBlock
  local bx, by, bw, bh = blockXYWH(b)
  local contentH = scrollBufferContentH(b) -- use the calculated scrollBuffer block height if there is one
  return XYWHtoMinMaxRect(bx, by, bw, contentH or bh)
end

function blockTileCount(db, bufH) -- how many 8192 tile buffers a block of height bufH needs
  if db ~= drawBlockIndex.content or bufH <= 8192 then return 1 end
  return math.min(math.ceil(bufH / 8192), buffIdx.contentTileHi - buffIdx.contentTileLo + 2)
end

function tileIdx(db, t) -- the buffer index of tile t of block db; tile 1 is the block's own buffer
  if t == 1 then return db end
  return buffIdx.contentTileLo + t - 2
end

function blockBufferH(db) -- the whole height of a block's buffer, summed across its tiles
  local _, h = gfx.getimgdim(db)
  if db ~= drawBlockIndex.content then return h end
  for t = 2, (contentTileCount or 1) do
    local _, tileH = gfx.getimgdim(tileIdx(db, t))
    h = h + tileH
  end
  return h
end

function blitBlockSlice(db, srcY, rows, destX, destY, w) -- blit the rows of partial and/or full tiles that make up the slice
  for t = 1, blockTileCount(db, srcY + rows) do
    local tileTop = (t-1) * 8192
    local _, tileH = gfx.getimgdim(tileIdx(db, t))
    local from, to = math.max(srcY, tileTop), math.min(srcY + rows, tileTop + tileH)
    if to > from then gfx.blit(tileIdx(db, t), 1, 0, 0, from - tileTop, w, to - from, destX, destY + from - srcY, w, to - from) end
  end
end

function dirtyZoneTheWholeBlock(db) -- optionally call with no db block defined to nuke the site from orbit
  if dirtyZones == nil then dirtyZones = {} end
  if db then -- called with a block defined, do that block
    dirtyZones[db] = wholeBlockRect(db)
  else -- called without a block defined, dirtyZone them all (each clamped to its own block region)
    for b in pairs(els) do dirtyZones[b] = wholeBlockRect(b) end -- drawBlocks are the first level of the els table
  end
end


  --------- 3-SLICE BUFFER RESIZING  ----------
  

function buildResizeInitialYHs() -- makes resizeInitialYHs, a track-indexed table of the contentY and scaledH of the track strips at the start of the resize, and initialH - its total h
  if not (trackContainer and trackContainer.stripByTrack) then return end
  local yhs = {scrollContentH = trackContainer.scrollContentH}
  local master = reaper.GetMasterTrack(0)
  local masterStrip = trackContainer.stripByTrack[master]
  if masterStrip and masterStrip.contentY and masterStrip.scaledH then yhs[master] = {contentY = masterStrip.contentY, scaledH = masterStrip.scaledH} end
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    local strip = trackContainer.stripByTrack[track]
    if strip and strip.contentY and strip.scaledH then yhs[track] = {contentY = strip.contentY, scaledH = strip.scaledH} end
  end
  resizeInitialYHs = yhs
end

function accumulateTrackContentYs(container) -- writes to each strip its contentY and centerY, then returns the total content height
  if not (container and container.stripByTrack) then return 0 end
  local showHiddenTracks, showPinnedTracks = reaper.GetToggleCommandStateEx(0, 43574), 1-reaper.GetToggleCommandStateEx(0, 43573)
  local runningContentY = 0 -- running total of all scrolling track Y space; final value is the block's scrollContentH
  local pinnedSpacerBefore = false -- to avoid drawing a pinned track's spacer if the next track also has a spacer (only ever one spacer) or its the last track

  local function positionStrip(track, isMaster) -- does all the layout and positioning of this track's strip, deals with it being pinned or hidden, and bumps runningContentY
    local strip = container.stripByTrack[track]
    if not strip then return end
    local B_TCPPIN  = strip.B_TCPPIN  or reaper.GetMediaTrackInfo_Value(track, "B_TCPPIN")
    local B_SHOWINTCP = isMaster and 1 or (strip.B_SHOWINTCP or reaper.GetMediaTrackInfo_Value(track, "B_SHOWINTCP")) -- track visibility. Already know that master visibility is true if its got this far.
    if (B_TCPPIN==0 or showPinnedTracks==0) and (B_SHOWINTCP>0 or showHiddenTracks==1) then -- not actively pinned or hidden
      local I_SPACER = strip.I_SPACER or reaper.GetMediaTrackInfo_Value(track, 'I_SPACER')
      if I_SPACER>0 or pinnedSpacerBefore then runningContentY = runningContentY + ((container.spacerSizePref or 16)*pixelScale) end
      pinnedSpacerBefore = false
      strip.contentY = runningContentY -- my content-space y is the current runningContentY, store that
      local tcpH = reaper.GetMediaTrackInfo_Value(track, "I_TCPH") * pixelScale
      strip.centerY = runningContentY + math.floor(0.5*tcpH) -- as used by cables and sockets.
      runningContentY = runningContentY + trackTotalH(track) -- bump for the next track
      if isMaster then runningContentY = runningContentY + math.floor(5 * gfx.ext_retina) end -- 5px is the little gap under an unpinned master
    else strip.contentY, strip.centerY = nil, nil -- else pinned or hidden so not part of the scrolling content
      if B_TCPPIN>0 and showPinnedTracks==1 and (B_SHOWINTCP>0 or showHiddenTracks==1) then
        if (strip.I_SPACER or reaper.GetMediaTrackInfo_Value(track, 'I_SPACER'))>0 then pinnedSpacerBefore = true end
      end
    end
  end

  if reaper.GetMasterTrackVisibility()&1~=0 then positionStrip(reaper.GetMasterTrack(0), true) end -- master is always top of its block (either pinned or scriolling) if its visible
  for i = 0, reaper.CountTracks(0)-1 do positionStrip(reaper.GetTrack(0, i)) end
  return runningContentY
end

function trackContentCenterY(track) -- returns centerY for a track, by track pointer
  local strip = trackContainer and trackContainer.stripByTrack and trackContainer.stripByTrack[track]
  return (strip and strip.centerY) or 0
end

-- resizeBand could easily want to be the entire height of the project (like if zooming all tracks) - not only would that require redrawing almost everything every frame, it would get into the 
-- sticky situation of needing to actually do a load of 8192 max height tiles. Instead, this limits the every frame redraw to the maximum that actually matters : window size.
function drawResizeBandContent(db, bx, by, bw, bh) -- draw the band's els content, with their new heights, into buffIdx.resizeBand
  local rb = resizeBand -- resizeBand format is {bandTop, bandInitialBottom, bandNewBottom, initialH, bandH}
  if not rb then return end
  if rb.bandH <= 0 then return end -- middle band shrank to nothing, don't bother drawing it.
  local scrollY = blockScrollY(db)
  local visTop, visBottom = math.max(rb.bandTop, -scrollY), math.min(rb.bandNewBottom, -scrollY + bh) -- only the part of the band that's on screen, so the buffer is never taller than the window
  if visBottom <= visTop then return end -- the band is offscreen
  local visH = toNearestPixel(visBottom - visTop)
  gfx.setimgdim(buffIdx.resizeBand, bw, visH)
  if gfx.dest ~= -1 then error('drawResizeBandContent must be called during screen compositing, but found gfx.dest == '..tostring(gfx.dest)) end -- fail loudly
  gfx.dest = buffIdx.resizeBand
  gfx.muladdrect(0, 0, bw, visH, 0,0,0,0, 0,0,0,0) -- wipe to transparent
  drawTarget = buffIdx.resizeBand
  drawingScrollBuffer = true -- tells all the element draws to skip their per-element scrollY
  local offX, offY = bx, by+visTop -- offsets for the el:draw

  for i, el in ipairs(els[db]) do
    if el.offStage ~= true then
      local eh = el.arrH or el.h or 0
      local ew = el.arrW or el.w or 0
      if ew > 0 and eh > 0 then
        local cTop = (el.arrY or el.y or 0) - by -- this element's top in content space
        if cTop < visBottom and (cTop + eh) > visTop then el:draw(offX, offY) end -- overlaps the band, so draw it into the mid buffer
      end
    end
  end

  drawingScrollBuffer, drawTarget, gfx.dest = false, -1, -1 -- put things back to normal
  return visTop, visBottom, visH
end

function compositeResizeBand(db, bx, by, bw, bh) -- composite the three slices - the screen visible bit of static top, the newly drawn band, and the screen visible bit of repositioned bottom
  local rb = resizeBand
  if not rb then return end
  local visTop, visBottom, visH = drawResizeBandContent(db, bx, by, bw, bh) -- draws the band into buffIdx.resizeBand (a no-op when rb.bandH<=0, e.g. a shrink-collapsed band)
  local scrollY, initialH = blockScrollY(db), rb.initialH or 0
  local bandTop, bandInitialBottom, bandNewBottom = rb.bandTop, rb.bandInitialBottom, rb.bandNewBottom

  local function blitBand(sourceBuffer, sourceHeight, contentTop, contentBottom, sourceTop) -- blit sourceBuffer rows starting at sourceTop into the on-screen content positions [contentTop, contentBottom)
    local screenTop, screenBottom = toNearestPixel(by + contentTop + scrollY), toNearestPixel(by + contentBottom + scrollY)
    local visibleTop, visibleBottom = math.max(screenTop, by), math.min(screenBottom, by + bh)
    if visibleBottom <= visibleTop then return end -- that's a nothing
    local sourceY = toNearestPixel(sourceTop) + (visibleTop - screenTop)
    local sliceHeight = visibleBottom - visibleTop
    if sourceY<0 then visibleTop = visibleTop-sourceY; sliceHeight = sliceHeight+sourceY; sourceY = 0 end -- apply negative sourceY as an offset to visibleTop and sliceHeight
    if sourceY + sliceHeight > sourceHeight then sliceHeight = sourceHeight-sourceY end -- use positive sourceY to correct sliceHeight
    if sliceHeight > 0 then
      gfx.a, gfx.mode = 1, 0
      if sourceBuffer == db then blitBlockSlice(db, sourceY, sliceHeight, bx, visibleTop, bw) -- the block's own (frozen, tiled) buffer
      else gfx.blit(sourceBuffer, 1, 0, 0, sourceY, bw, sliceHeight, bx, visibleTop, bw, sliceHeight) end
    end
  end

  blitBand(db, initialH, 0, bandTop, 0) -- blit the static top
  blitBand(db, initialH, bandNewBottom, bandNewBottom + (initialH - bandInitialBottom), bandInitialBottom) -- blit the repositioned bottom
  if visTop then blitBand(buffIdx.resizeBand, visH, visTop, visBottom, 0) end -- if it isn't zero height then blit the middle band
  gfx.a, gfx.mode = 1, 0 -- put them back to normal
end


function hasOverlap(x, y, w, h, dirtyZone) -- returns true if the rect (x,y,w,h) overlaps the dirty zone rectangle
  return x < dirtyZone.xMax and (x + w) > dirtyZone.xMin and y < dirtyZone.yMax and (y + h) > dirtyZone.yMin
end

function mouseDrag(self)
  if dragStart == nil then 
    dragStart = {x=gfx.mouse_x, y=gfx.mouse_y}
    --draggingEl = self
  end
  local dX, dY = gfx.mouse_x - dragStart.x, gfx.mouse_y - dragStart.y
  
  local ctrl = gfx.mouse_cap&4
  if ctrl == 4 then -- ctrl
    if dragStart.fine ~= true then
      dragStart = {x=dragStart.x+dX, y=dragStart.y+dY}
      dragStart.fine = true
    end
    dX, dY = (gfx.mouse_x - dragStart.x)*0.25, (gfx.mouse_y - dragStart.y)*0.25
  end
  return dX/scaleMult, dY/scaleMult --divide by scaleMult because all calculations are at 100%
end

El = {}
function El:addToDirtyZone(x,y,w,h) -- call with defined xywh, or without to use the element's bounds.
  if self.excludeFromDirtyZone then return end  -- flagged to not include this element, probably because its a big background
  local x,y,w,h = x or self.arrX or self.x or 0, y or self.arrY or self.y or 0, w or self.arrW or self.w or 0, h or self.arrH or self.h or 0
  local db = self.drawBlock or drawBlockIndex.base
  if dirtyZones == nil then dirtyZones = {} end
  if dirtyZones[db] == nil then dirtyZones[db] = {} end
  expandRectToInclude(dirtyZones[db], x, y, w, h) -- grow this block's dirtyZone (a min/max rect) to also enclose this element's bounds
end




function El:new(o)
  local o = o or {}
  self.__index = self
  if o.parent == 'none' then o.parent = nil
  else o.parent = o.parent or canvas 
  end
  
  o.arrange = function(self)
 
    local preArrX, preArrY, preArrW, preArrH = o.arrX, o.arrY, o.arrW, o.arrH -- capture the PREVIOUS frame's fully-resolved position, before it gets reset, so the end-of-arrange 'has this moved?' test compares like-for-like
    o.arrX, o.arrY, o.arrW, o.arrH = o.scaledX or 0, o.scaledY or 0, o.scaledW or 0, o.scaledH or 0

 
    if o.parent then
      o.flowHidden, o.parentClippedHidden = nil, nil
      local xPadding, yPadding = 0,0
      if o.parent.scaledXInnerPadding then xPadding = o.parent.scaledXInnerPadding end
      if o.parent.scaledYInnerPadding then yPadding = o.parent.scaledYInnerPadding end
      if xPadding==0 and yPadding==0 and o.parent.scaledInnerPadding then
        xPadding, yPadding = o.parent.scaledInnerPadding, o.parent.scaledInnerPadding
      end
      
      if o.flowEl~=nil then
        local fx = o.arrX + (o.flowEl.arrX or o.flowEl.x) + (o.flowEl.arrW or o.flowEl.w) + xPadding
        local fy = o.arrY + (o.flowEl.arrY or o.flowEl.y)
        if (fx + xPadding + o.arrW) > (o.parent.arrX + (o.parent.arrW or 0)) then -- then flow to the next row
          fx = (o.arrX or o.x) + (o.parent.arrX or o.parent.x or 0) + xPadding
          fy = (o.arrY or o.y) + findBiggestFlowY(self.flowEl) + yPadding
        end
        o.arrX, o.arrY = fx, fy
        
        if ((o.arrY or o.y) + (o.arrH or o.h) + yPadding) > ((o.parent.arrY or o.parent.y) + (o.parent.arrH or o.parent.h)) and o.parent.isScrollbarParentY~=true then
          o.flowHidden = true -- el has extended below the bottom of its parent
        end
        
      else
        o.arrX = (o.parent.arrX or o.parent.x or 0) + o.arrX + xPadding
        if o.screenY then -- an absolute screen position has been set
          local _, screentoclientY = gfx.screentoclient(0,0)
          if OS:find("Win") == nil and OS ~= 'Other' then o.arrY = o.screenY
          else o.arrY = o.screenY + screentoclientY
          end
        else o.arrY = (o.parent.arrY or o.parent.y or 0) + o.arrY + yPadding 
        end
      end
      
      if o.parent.isScrollbarParentY==true and o.ignoreScrollY ~= true then
        if o.arrY+o.arrH+yPadding-o.parent.arrY > (o.parent.scrollableH or 0) then o.parent.scrollableH = o.arrY+o.arrH+yPadding-o.parent.arrY end -- I am the deepest scroll
      end
      
      if o.parent.isScrollbarParentY~=true then -- non-scrolling parents clip their content
        if o.arrX+o.arrW+xPadding > (o.parent.arrX or o.parent.x) + (o.parent.arrW or o.parent.w) then o.parentClippedHidden = true end -- doesn't fit inside parent
        if o.arrY+o.arrH+yPadding > (o.parent.arrY or o.parent.y) + (o.parent.arrH or o.parent.h) then o.parentClippedHidden = true end -- doesn't fit inside parent
      end
      if o.ignoreParentClippedHidden and o.ignoreParentClippedHidden~=false then o.parentClippedHidden = nil end
      
    end

    --add e.g. to element definition : b={toEdge, canvas, 'bottom', 0.5}
    if o.l ~= nil then o.arrX = o.l[1](self,'left',o.l[4]) end
    if o.t ~= nil then o.arrY = o.t[1](self,'top',o.t[4]) end
    if o.r ~= nil then o.arrW = o.r[1](self,'right',o.r[4]) end
    if o.b ~= nil then o.arrH = o.b[1](self,'bottom',o.b[4]) end
    if o.minW ~= nil then
      local m = o.minW
      if type(m)=='table' then m = m.value end -- minW might be {value=} in a minW table
      if o.arrW < m*scaleMult then o.arrW = m*scaleMult end
    end
    if o.minH ~= nil then
      local m = o.minH
      if type(m)=='table' then m = m.value end -- minH might be {value=} in a minH table
      if o.arrH < m*scaleMult then o.arrH = m*scaleMult end
    end
    if o.cV ~= nil then o.arrY = o.cV[1](self,'centerV') end -- vertical centering. Needs to be after o.b and o.minH are processed because it uses the final arrH
    if o.cH ~= nil then o.arrX = o.cH[1](self,'centerH') end -- horizontal centering, uses the final arrW

    if o.offStage == true then o.arrW, o.arrH = nil, nil end -- I'm not even here, so I shouldn't affect flow or whatnot
    if self.isScrollbarParentY==true then self:propagateScrollParentY(self) end -- I am scrollParentY, recursively set that in all my children 
    if o.onArrange then o:onArrange() end
    
    -- element is fully arranged, can now be added to a dirtyZone so that it is drawm
    if o.pendingDirtyZone and o.arrW and o.arrW>0 and o.arrH and o.arrH>0 then -- pendingDirtyZone flag means this element has just been created
      self:addToDirtyZone() --  dirtyZone it for its first draw
      o.pendingDirtyZone = nil --  clear that
    elseif o.arrX~=preArrX or o.arrY~=preArrY or o.arrW~=preArrW or o.arrH~=preArrH then -- arrange has indeed just resized / moved this element
      o:addToDirtyZone(preArrX, preArrY, preArrW, preArrH) -- dirty the old position, its not there any more
      self:addToDirtyZone() -- dirty the new position
    end


  end -- end of arrange function
  
  o.draw = function(self)
    if self.col then setCol(self.col) end
    
    --override the drawing of an el by returning false here, for example...
    if o.offStage == true then return false end -- I was intentionally set as it not being all about me
    if o.flowHidden == true then return false end -- arrange flowed me outside my parent
    if o.parent and o.parent.flowHidden == true then return false end -- my parent was flowHidden so I am too
    if o.parentClippedHidden == true then return false end -- I don't fit in my parent
    if o.parent and o.parent.parentClippedHidden == true then return false end -- my parent was clippedHidden so I am too
    
    if o.onDraw then o:onDraw(self) end
  end
  
  if o.onFps then
    needingFps[#needingFps + 1] = o
    o.myNextFpsTime = 0 -- initialize to trigger immediately on first frame
  end
  
  AddEl(o)
  setmetatable(o, self)
  return o
end

function El:dirtyWholeBlock()
  dirtyZoneTheWholeBlock(self.drawBlock)
end

function El:purge()
  --msg('purging')
  
  for j,k in pairs(needingFps) do -- if you're listed in needingFps then remove that
    if k == self then
      table.remove(needingFps, j)
      break
    end
  end
  
  for _,drawBlock in pairs(els) do
    for j,k in pairs(drawBlock) do
      if k == self then
        if self.children ~= nil then 
          for l,m in pairs(self.children) do
            m:purge() 
          end 
        end
        self:addToDirtyZone() -- dirty the area before removing
        table.remove(drawBlock,j)
      end
    end
  end
end


function El:setOffStage(bool)
  local setting = bool or false
  self:addToDirtyZone() -- dirty current position before visibility changes
  if self.children ~= nil then
    for l,m in pairs(self.children) do
      m:setOffStage(bool) 
    end 
  end
  self.offStage = setting
end

function El:propagateScrollParentY(parent)
  if self.children ~= nil then 
    for j,k in pairs(self.children) do
      if k.ignoreScrollY~=true then -- I don't scroll, and neither do my children
        k:propagateScrollParentY(parent)
        k.scrollParentY = parent
      end
    end 
  end
end


function El:primitive(props)
  local o = self:new(props)
  o.shape = props.shape or "rect"
  o.x = props.x or 0
  o.y = props.y or 0
  o.w = props.w or 50
  o.h = props.h or 50
  o.col = props.col or {0,0,0,0}
  local base_draw = o.draw -- Save the base element's methods

  o.draw = function(self, offsetX, offsetY)
    
    offsetX, offsetY = offsetX or 0, offsetY or 0 -- draw offset (e.g. dirtyZone origin)
    local scrollY = 0
    if self.scrollParentY and not drawingScrollBuffer then scrollY = self.scrollParentY.scrollY end -- drawingScrollBuffer is a boolean whether this element is being drawn to a scrollBuffer
    local drawX, drawY, drawW, drawH = (self.arrX or self.x) - offsetX, (self.arrY or self.y) + scrollY - offsetY, self.arrW or self.w, self.arrH or self.h
    if base_draw(self) ~= false then -- call the inherited draw, which also checks if the el is hidden and returns false
      
      local drawCircle = function(x,y,w)
        if w&1==0 then -- cicle width is an even number but Reaper circles must be odd
          local x = x-1
          gfx.circle(x+w/2,y+(w/2),(w-2)/2,1,1)
          gfx.circle(x+w/2,y+(w/2)-1,(w-2)/2,1,1)
          gfx.circle(x+(w/2)+1,y+(w/2)-1,(w-2)/2,1,1)
          gfx.circle(x+(w/2)+1,y+(w/2),(w-2)/2,1,1)
        else
          local radius = (w-1)/2 -- WARNING this corrects for Reaper snapping half pixels (from an odd radius circle) 1px down, but you may have manually accounted for that elsewhere
          gfx.circle(x+radius ,y + radius, radius, 1)
        end
      end
      
      gfx.dest = drawTarget
      if self.shape == "circle" then drawCircle(drawX, drawY, drawW)
        
      elseif self.shape == 'poly' then
        local passList = {}
        for i,v in pairs(self.coords) do
          table.insert(passList, (v[1]*scaleMult) + drawX)
          table.insert(passList, (v[2]*scaleMult) + drawY)
        end
        gfx.triangle(table.unpack(passList))
        
      elseif self.shape=='capsule' then    
        if drawW>drawH then -- horizontal capsule
          drawCircle(drawX, drawY, drawH)
          gfx.rect(drawX+(drawH/2), drawY, drawW-drawH, drawH)
          drawCircle(drawX+drawW-drawH, drawY, drawH)
        else -- vertical capsule
          drawCircle(drawX, drawY, drawW)
          gfx.rect(drawX, drawY+(drawW/2), drawW, drawH-drawW)
          drawCircle(drawX, drawY+drawH-drawW, drawW)
        end

      elseif self.shape=='roundRect' then
        local r = self.shapeRounding
        drawCircle(drawX, drawY, r+r)
        gfx.rect(drawX+r, drawY, drawW-r-r, r)
        gfx.rect(drawX, drawY+r, r, drawH-r-r)
        drawCircle(drawX+drawW-r-r, drawY, r+r)
        gfx.rect(drawX+drawW-r, drawY+r, r, drawH-r-r)
        drawCircle(drawX, drawY+drawH-r-r, r+r)
        drawCircle(drawX+drawW-r-r, drawY+drawH-r-r, r+r)
        gfx.rect(drawX+r, drawY+drawH-r, drawW-r-r, r)
        gfx.rect(drawX+r, drawY+r, drawW-r-r, drawH-r-r)

      elseif self.shape == "rect" and self.w and self.h then

        paintRect(drawX, drawY, drawW, drawH, self.col, self.colB, self.deg)
      end
      
      if self.img ~= nil then
        
        maskBuffer = nil
        if self.maskedCol then maskBuffer = buffIdx.colIImgMask end
        local imageTile = self.tile or false
        gfx.a = (self.img.a or 255) / 255
        self.drawImg = scaleToDrawImg(self.img) -- adds _150 or _200 to name
        if self.imgIdx == nil then self.imgIdx = getImage(self.drawImg) end
        if self.measuredImgW==nil or self.measuredImgH==nil then self.measuredImgW, self.measuredImgH = gfx.getimgdim(self.imgIdx) end
        local pinkAdjustedImgW, pinkAdjustedImgH = self.measuredImgW, self.measuredImgH
        local srcX, srcY, pinkXY, pinkWH = 0, 0, 1, 2
        if bufferPinkValues[self.imgIdx] then pinkAdjustedImgW, pinkAdjustedImgH = self.measuredImgW-2, self.measuredImgH-2 end

        local frameW = nil
        if self.iType ~= nil then
          if self.iType == 3 or self.iType == '3_manual' then 
            frameW = pinkAdjustedImgW/3 -- pinkAdjustedImgW is just measuredImgW, or that minus pink
            srcX = (self.iFrame or 0) * (frameW or 0)
          end
        end
        
        if bufferPinkValues[self.imgIdx] then -- image has pink
          local tx, ly, bx, ry = bufferPinkValues[self.imgIdx].tx, bufferPinkValues[self.imgIdx].ly, bufferPinkValues[self.imgIdx].bx, bufferPinkValues[self.imgIdx].ry
          local needsStretching = not ((frameW or self.measuredImgW) == drawW and pinkAdjustedImgH == drawH) -- could be pink stretched, but isn't being
          local maskTop, maskH = 0, drawH
          if maskBuffer then
            local _, targetH = gfx.getimgdim(drawTarget)
            if targetH > 0 then maskTop = math.max(0, -drawY); maskH = math.min(drawH, targetH - drawY) - maskTop end -- only make a mask for the section that is in drawTarget
          end

          if needsStretching then -- do pink stretching
            local srcW = (frameW and frameW+2-tx-bx) or (self.measuredImgW-tx-bx)
            if maskH > 0 then pinkBlit(self.imgIdx, srcX, srcY, drawX, drawY, tx, ly, bx, ry, srcW, self.measuredImgH-ly-ry, drawW-tx-bx+pinkWH, drawH-ly-ry+pinkWH, imageTile, maskBuffer, nil, maskTop, maskH) end
          else --its a pink image, but its going to drawn at size, so just simple blit it.
            if maskBuffer then msg('Error : tried simplified blitting of a complex mask image') end
            gfx.blit(self.imgIdx, 1, 0, srcX+pinkXY, srcY+pinkXY, drawW, drawH, drawX, drawY, drawW, drawH)
          end
          
          if maskBuffer and needsStretching and maskH > 0 then -- pinkBlit will have prepared a mask instead of drawing to screen, now use it
            gfx.dest = maskBuffer
            gfx.muladdrect(0, 0, drawW, maskH, 0, 0, 0, (self.maskedCol[4] or 255)/255, self.maskedCol[1]/255, self.maskedCol[2]/255, self.maskedCol[3]/255, 0)
            gfx.dest = drawTarget
            gfx.blit(maskBuffer, 1, 0, 0, 0, drawW, maskH, drawX, drawY + maskTop, drawW, maskH)
            gfx.setimgdim(maskBuffer, 0, 0) -- close that buffer
          end
        else --image with no pink, simple blit
          
          if maskBuffer then -- no pink, is masked
            --msg('here '..maskBuffer..', self.measuredImgW '..self.measuredImgW..' self.measuredImgH '..self.measuredImgH..', self.maskedCol[1] '..self.maskedCol[1])
            gfx.setimgdim(maskBuffer, frameW or self.measuredImgW, self.measuredImgH) -- create the buffer for this mask.
            gfx.dest = maskBuffer
            gfx.blit(self.imgIdx, 1, 0, srcX, srcY, frameW or self.measuredImgW, self.measuredImgH, 0, 0, frameW or self.measuredImgW, self.measuredImgH)
            gfx.muladdrect(0, 0, frameW or self.measuredImgW, self.measuredImgH, 0, 0, 0, (self.maskedCol[4] or 255)/255, self.maskedCol[1]/255, self.maskedCol[2]/255, self.maskedCol[3]/255, 0)
            gfx.dest = drawTarget
            gfx.blit(maskBuffer, 1, 0, 0, 0, frameW or self.measuredImgW, self.measuredImgH, drawX, drawY, drawW, drawH)
            gfx.setimgdim(maskBuffer, 0, 0) -- close that buffer
          else -- no pink, not masked, just a wholesome vanilla blit
            gfx.blit(self.imgIdx, 1, 0, srcX, srcY, frameW or self.measuredImgW, self.measuredImgH, drawX, drawY, drawW, drawH)
          end
        end
        gfx.dest, gfx.a, gfx.mode = drawTarget, (self.img.a or 255)/255, 0 -- put things back to normal. Sigh.
      end
      
      if self.text ~= nil then
        local p = (self.text.padding or textPadding) * scaleMult
        local scrollbarWidth = (self.textScrollbar and not self.textScrollbar.offStage) and (self.textScrollbar.scaledW or self.textScrollbar.w or 0) or 0
        local tx,tw = toNearestPixel(drawX + p), toNearestPixel(drawW - 2*p - scrollbarWidth)
        local style = (self.text.style + textScaleOffs) or 1
        local textScrollY = (self.isScrollbarParentY and self.scrollY) or 0
        local ty,th = toNearestPixel(drawY + textScrollY), toNearestPixel(drawH)

        if self.text.vertical==true then -- a reduced feature set, single line, vertical text draw
          textVertical(self.text.str,tx,drawY,tw,drawH,self.text.align,self.text.col,style)
          
        elseif self.knockoutText==true then -- rect in text colour, with the text knocked out 
          gfx.dest = buffIdx.vertText -- steal the temp buffer you use for vertical text
          gfx.setimgdim(buffIdx.vertText, tw, th)
          text(self.text.str,0,0,tw,th,self.text.align,{255,255,255},style,self.text.lineSpacing,self.text.vCenter,self.text.wrap,self,self.text.paragraphSpacing,self.text.allowScrollbar,drawY,drawH)
          gfx.muladdrect(0,0,tw,th, 0,0,0,-1, self.text.col[1]/255,self.text.col[2]/255,self.text.col[3]/255,1 ) -- invert by doing *-1 + 1. 0 becomes 1, 0.5 becomes 0.5, 1 becomes 0
          gfx.dest, gfx.a = drawTarget, (self.text.col[4] or 255)/255 -- set up to draw that to screen (well, drawTraget)
          gfx.blit(buffIdx.vertText, 1, 0, 0,0, tw,th, tx,ty,tw,th)
          gfx.setimgdim(buffIdx.vertText,0,0) -- clear that
        
        else text(self.text.str,tx,ty,tw,th,self.text.align,self.text.col,style,self.text.lineSpacing,self.text.vCenter,self.text.wrap,self,self.text.paragraphSpacing,self.text.allowScrollbar,drawY,drawH)
        end
        
        if self.text.wrap and self.text.allowScrollbar and self.textOverflow and self.textOverflow > 0 and not self.textScrollbar then -- then make a scrollbar
          self.isScrollbarParentY = true
          self.scrollY = 0
          self.scrollableH = self.textScrollableH or 0
          self.textScrollbar = El:scrollbar{parent=self.parent, scrollTarget=self, x=-10+(-6/scaleMult), w=10, minThumbH=16,  img=self.scrollBarImg, bgCol=self.scrollBarBgCol}-- +(-6/scaleMult) because of some weird border thing
          self.mouseWheel = function(textEl, wheel_amt)
            if textEl.textScrollbar and textEl.textScrollbar.bar then textEl.textScrollbar.bar:mouseWheel(wheel_amt) end -- mousewheeling the text box mousewheels the scrollbar
          end 
          doArrange = true
        end
      end
      
    end
  end -- end of draw function
  
  if o.img then
    o.onDpiChange = function(self)
      o.drawImg, o.imgIdx, o.measuredImgW, measuredImgH = nil, nil, nil, nil
    end
  end
  
  return o
end

function El:rect(props)
  props = props or {}
  props.shape = "rect"
  return self:primitive(props)
end

function El:button(props)
  props = props or {}
  if props.img and props.iType==nil then props.iType=3 end
  return self:primitive(props)
end


function El:toggleValueButton(props)
  props = props or {}
  local button = self:button(props)

  if props.buttonStyle=='slideDot' then
    El:primitive{parent=button, x=0, y=0, w=props.w, h=props.h, shape='capsule', col=props.colFg, interactive = false}
    El:primitive{parent=button, x=2, y=2, w=props.w-4, h=props.h-4, shape='capsule', col=props.colBg, interactive = false}
    button.dot = El:circle{parent=button, x=4, y=4, w=props.h-8, h=props.h-8,  col=props.colFg, interactive = false}
  end

  button.onMouseDown = function(self, mods)
    if props.onToggle then
      local currentValue = props.getValue and props.getValue(self) or 0
      props.onToggle(self, currentValue, mods)
    end
    self:onReaperChange() -- onReaperChange does the image change
    self:addToDirtyZone()
  end

  
  button.onReaperChange = function(self)
    local currentValue = props.getValue and props.getValue(self) or 0
    if self.paramV == nil or self.paramV ~= currentValue then

      if props.img then
        local imgName = props.img:gsub('_off$', ''):gsub('_on$', '') -- image name without '_off' or '_on'
        if currentValue==0 or currentValue==false or currentValue==nil then self.img = imgName..'_off'
        else self.img = imgName..'_on'
        end
        self.imgIdx = nil
      end

      if props.buttonStyle=='slideDot' then
        if currentValue==0 or currentValue==false or currentValue==nil then
          self.dot.col = self.colFg
          self.dot.x = 4
          self.dot:scaleDimensions() ; doArrange = true
        else
          self.dot.col = self.colDotOn
          self.dot.x = self.w-self.h+4
          self.dot:scaleDimensions(); doArrange = true
        end
      end

      self.paramV = currentValue
    end
  end
  
  button:onReaperChange() -- run it when you first make it
  return button
end

function El:radioButtons(props)
  props = props or {}
  local border = 6
  local container = self:rect{parent=props.parent, x=props.x, y=props.y, flow=props.flow, w=props.w, h=((props.h+props.gutter)*#props.entries)+(border*2), col=props.col, 
    entries=props.entries, value=props.value}
  
  for i, entry in ipairs(props.entries) do 
    local thisEntry = El:rect{parent=container, x=border, y=((i-1)*(props.h+props.gutter))+border, w=props.w-(border*2), h=props.h, interactive=false, col={255,60,60,0}, value=container.entries[i].title}
    local button = El:toggleValueButton{parent=thisEntry, x=0, y=0, w=20, h=20, img='button_fillDot',
          getValue = function(self)
            if self.parent.value == self.parent.parent.value.value then return 1 else return 0 end
          end,
          onToggle = function(self, currentValue)
            if currentValue==0 then self.parent.parent.value.value = self.parent.value end
            doPopulate = true -- god bless the big hammer
          end
        }
    local label = El:rect{parent=thisEntry, x=0, y=0, flow=true, w=props.w-20-(border*2), h=props.h, col={255,60,255,0},
      text={style=2, align=4, str=entry.label or '-', col=props.text.col, mouseOverCol=props.text.mouseOverCol},
      onMouseDown = function(self)
        button:onMouseDown() -- clicking the label is like clicking the button
      end
      }
  end
  
  return container
end

function El:circle(props) -- draws a circle centred at xy if radius provided, otherwise fitting a box from xy to xy+wh
  props = props or {}
  props.shape = "circle"
    if props.radius ~= nil then
      props.x = props.x - props.radius
      props.y = props.y - props.radius
      props.w, props.h = props.radius*2, props.radius*2
      props.radius = nil -- go away
    end
  return self:primitive(props)
end

function El:polygon(props)
  props = props or {}
  props.shape = "poly"
  return self:primitive(props)
end

function El:stripFill(props) -- a rect ('fill') directly painted with 1px strips. El props include a 'colAt' function that returns the r,g,b (and perhaps a second r,g,b, for a gradient) at each i
  local fill, colA, colB = self:rect(props), {0,0,0}, {0,0,0}
  fill.draw = function(self, offsetX, offsetY) -- drawn straight into the buffer
    if self.offStage == true or self.parentClippedHidden == true or self.flowHidden == true then return end
    local x,y,w,h = (self.arrX or 0) - (offsetX or 0), (self.arrY or 0) - (offsetY or 0), self.arrW or 0, self.arrH or 0
    gfx.dest = drawTarget
    if self.axis == 'y' then -- rows
      local n = math.floor(h/scaleMult) -- work on sub-pixels at HiDPI so its still one strip per pixel when its scaled back up again. Maybe swap this.
      for i = 0, n-1 do
        local r, g, b, r2, g2, b2 = props.colAt(i, n)
        colA[1], colA[2], colA[3] = r, g, b
        if r2 then colB[1], colB[2], colB[3] = r2, g2, b2 end
        paintRect(x, y + i*scaleMult, w, scaleMult, colA, r2 and colB or nil, 0) -- a colB ramps across the row
      end
    else -- columns
      local n = math.floor(w/scaleMult) -- work on sub-pixels at HiDPI so its still one strip per pixel when its scaled back up again. Maybe swap this.
      for i = 0, n-1 do
        local r, g, b, r2, g2, b2 = props.colAt(i, n)
        colA[1], colA[2], colA[3] = r, g, b
        if r2 then colB[1], colB[2], colB[3] = r2, g2, b2 end
        paintRect(x + i*scaleMult, y, scaleMult, h, colA, r2 and colB or nil, 90) -- a colB ramps down the column
      end
    end
  end
  return fill
end

function El:trackStrip(props)
  props = props or {}
  props.x, props.w, props.r = 0, 0, {toEdge, canvas, 'right', 1}
  props.xInnerPadding, props.ignoreParentClippedHidden = props.xInnerPadding or 6, true
  props.onReaperChange = function (self) -- shared sends/folders strip onReaperChange: re-populate if the track's envelope count changed
    if reaper.ValidatePtr(self.track, 'MediaTrack*') then
      local envCount = reaper.CountTrackEnvelopes(self.track)
      if self.cachedEnvData then
        if self.cachedEnvData.count ~= envCount then doPopulate = true end
        for envIdx = 0, envCount - 1 do
          local env = reaper.GetTrackEnvelope(self.track, envIdx)
          if self.cachedEnvData[env] and self.cachedEnvData[env].hasOwnLane ~= envHasOwnLane(env) then doPopulate = true; break end -- env has changed media lane or hidden state
        end
      end
      if self.trackColFill then -- has a custom colour, but has it changed?
        local newCol = trackStripFillCol(self.track)
        if RGBNotSame(self.col, newCol) then self.col = newCol; self:addToDirtyZone() end
      end
    end
  end
  
  props.onArrange = function(self) 
    if reaper.ValidatePtr(self.track, 'MediaTrack*') then
      local newY, tcp_h, screenY = getTrackYPos(self.track), reaper.GetMediaTrackInfo_Value(self.track, "I_TCPH")*pixelScale, getTrackScreenY(self.track)
      self.screenY = screenY -- store that
      
      if self.drawBlock==drawBlockIndex.pinned then self.arrY = self.screenY or self.rawTrackY -- pinned block has a fixed screen space Y 
      else self.arrY = (self.parent.arrY or 0) + (self.contentY or 0) -- scrolling block, make arrY (screen-space like normal stuff) from its parent's y plus its content-space y (content realtive to the scrolling buffer)
      end
      
      local alreadyInScreenBounds = self.stripInScreenBounds -- save this before recalculating it
      local totalH = trackTotalH(self.track)
      self.stripInScreenBounds = (screenY + totalH)>0 and screenY<gfx.h
      if self.stripInScreenBounds then -- ignore off-screen envs
        local envCount = (self.cachedEnvData and self.cachedEnvData.count) or reaper.CountTrackEnvelopes(self.track)
        self.cachedEnvData = {count = envCount}
        for envIdx = 0, envCount - 1 do -- gather all envelope data
          local env = reaper.GetTrackEnvelope(self.track, envIdx)
          local I_TCPH = reaper.GetEnvelopeInfo_Value(env, "I_TCPH")*pixelScale
          local I_TCPY = reaper.GetEnvelopeInfo_Value(env, "I_TCPY")*pixelScale
          local hasOwnLane = envHasOwnLane(env)
          self.cachedEnvData[env] = {h=I_TCPH, y=I_TCPY, hasOwnLane=hasOwnLane}
        end
      end
      if not alreadyInScreenBounds and self.stripInScreenBounds then doReaperGet = true end -- just came into view; do onReaperChange to get up to date gubbins
      self.cachedTcpH, self.arrH, self.scaledH, self.rawTrackY = tcp_h, totalH, totalH, newY
    end
  end
  if not props.trackColFill or props.track == reaper.GetMasterTrack(0) then props.trackColFill = nil -- colouring the strip : not these
  else props.col = trackStripFillCol(props.track) --..yes these
  end
  local strip = self:rect(props)
  strip.B_TCPPIN, strip.B_SHOWINTCP, strip.I_SPACER = reaper.GetMediaTrackInfo_Value(props.track, "B_TCPPIN"), reaper.GetMediaTrackInfo_Value(props.track, "B_SHOWINTCP"), reaper.GetMediaTrackInfo_Value(props.track, "I_SPACER")
  if strip.stripByTrack then strip.stripByTrack[strip.track] = strip end -- add yourself to trackContainer.stripByTrack (stripByTrack=trackContainer.stripByTrack is in props)
  return strip
end


function El:dropDown(props)
  props = props or {}
  props.text, props.img = props.text or {}, props.img or 'dropDown'
  if props.img == 'none' then props.img = nil end
  
  if props.values then -- values (which is option/value pairs) supercedes options, use its entries to build the options table
    local options = {}
    for i, entry in ipairs(props.values) do 
      if props.selectedIndex==nil and entry.title == props.value.value then props.selectedIndex = i end  -- set selectedIndex if it isn't provided
      table.insert(options, entry.value) 
    end
    props.options = options
  else props.options = props.options or {'Option 1', 'Option 2', 'Option 3'}
  end
  
  local container = self:rect(props)
  container.options, container.values, container.selectedIndex, container.dropStyle = props.options, props.values, props.selectedIndex, props.dropStyle
  container.dropAnchor = El:rect{parent=container, x=0, y=0, t={toEdge, container, 'bottom', 1}, col={255,0,0,255}} -- where the drop will drop from
  
  container.onMouseDown = function(self)
    
    if self.dropStyle then -- custom drawn dropdown
    
      if self.dropDownMenu and self.dropDownMenu.offStage==false then -- don't worry, its born false
        self.dropDownMenu:setOffStage(true) -- dropDown is already onStage, close it
        if props.imgOpen and self.imgClosed then self.img, self.imgIdx, self.imgClosed = self.imgClosed, nil, nil end -- swap the button image
      else -- else make it or bring it onStage
        if props.imgOpen then self.imgClosed, self.img, self.imgIdx = self.img, props.imgOpen, nil end -- swap the button image
        if not self.dropDownMenu then -- first time click, make the stuff 
          
          gfx.setfont(self.dropStyle.text.style) -- going to measure the options for the longest name. Ovwerall text style should be set to the biggest you used in this dropStyle
          local longest = 0 
          for i, j in ipairs(self.options) do 
            local thisLength = gfx.measurestr(j or '') + 12 + (props.iconW or 0)
            if thisLength > longest then longest = thisLength end
          end
          
          local iHeight, margin = self.dropStyle.h or 20, self.dropStyle.margin or 0
          local subRowH, subRowGapY = props.subRowH or 0, props.subRowGapY or 0 -- height of a subRow under each row's text, with a y-offset so it can tuck in a bit
          local rowH = iHeight + subRowGapY + subRowH
          self.dropDownMenu = El:rect{ parent=container, drawBlock=drawBlockIndex.dropDown, boundElCandidate=true, x=-4, y=props.h, img=self.dropStyle.bgImg,
            w=longest +margin +margin, h=(#self.options*rowH) +margin +margin,  col=self.dropStyle.col, ignoreParentClippedHidden=true, offStage=false,
            onValueChange = function(self, index)
              for i, child in ipairs(self.children) do -- style the kids 
                local rowStyle, style = 'row'..i, nil
                if i == self.parent.selectedIndex then rowStyle = rowStyle..'sel' end
                if self.parent.dropStyle[rowStyle] then style = rowStyle -- defined row styles have been provided
                else -- otherwise do odd/even styling
                  style = 'odd'
                  if i % 2 == 0 then style = 'even' end
                  if i == self.parent.selectedIndex then style = 'sel' end
                end
                child.style = style
                child.col = self.parent.dropStyle[style].col
                child.textEl.text.style = self.parent.dropStyle[style].text.style
                child.textEl.text.col, child.iconEl.maskedCol = self.parent.dropStyle[style].text.col, self.parent.dropStyle[style].text.col
              end
            end,
            mouseAwayGreedy = function(item)
              addTimer(self,'dropDownMenu',1) 
            end,
            }
          
          self.onTimerComplete = {dropDownMenu = function()
            self.dropDownMenu:setOffStage(true)
            removeClickAwayCheck(self.dropDownMenu)
            end}
          
          self.dropDownMenu.onClickAway = function(self)
            self:setOffStage(true)
            removeClickAwayCheck(self)
          end
          
          for i, option in ipairs(self.options) do -- populate the items into the dropDownMenu
            local thisIconW, thisImg = 0, nil
            if self.values and self.values[i].icon then thisIconW = props.iconW or iHeight; thisImg = self.values[i].icon or nil end
            local item = El:rect{parent=self.dropDownMenu, x=margin, y=((i-1)*rowH)+margin, w=longest, h=rowH, col={0,0,0,0}, itemIndex=i}
            item.iconEl = El:rect{parent=item, x=2, y=2, w=thisIconW, h=iHeight-4, maskedCol={255,255,255}, img=thisImg, interactive=false}
            item.textEl = El:rect{parent=item, x=thisIconW, y=0, w=longest-thisIconW, h=iHeight, text={align=4, str=option}, col={0,0,0,0}, interactive=false}
            if subRowH>0 then -- optional subRow under each row's text
              item.subRowEl = El:rect{parent=item, x=0, y=iHeight+subRowGapY, w=longest, h=subRowH, col={0,0,0,0}, interactive=false}
              if self.values and self.values[i].fillSubRow then self.values[i].fillSubRow(item.subRowEl) end -- this value has a fillSubRow function, do it
            end

            item.mouseOver = function(item)
              local style = item.style or 'odd'
              item.col = self.dropStyle[style].hoverCol
              item.textEl.text.style = self.dropStyle[style].hoverText.style
              item.textEl.text.col, item.iconEl.maskedCol = self.dropStyle[style].hoverText.col, self.dropStyle[style].hoverText.col
              item:addToDirtyZone()
            end
            
            item.mouseAway = function(item)
              local style = item.style or 'odd'
              item.col = self.dropStyle[style].col
              item.textEl.text.style = self.dropStyle[style].text.style
              item.textEl.text.col, item.iconEl.maskedCol = self.dropStyle[style].text.col, self.dropStyle[style].text.col
              item:addToDirtyZone()
            end
            
            item.onMouseDown = function(item)
              container.selectedIndex = item.itemIndex
              if container.text then container.text.str = container.options[container.selectedIndex] end
              if props.onChange then props.onChange(container.selectedIndex, container.options[container.selectedIndex],container) end
              self.dropDownMenu:setOffStage(true)
            end
            
          end
        else
          removeTimer(self.dropDownMenu,'dropDownMenu')
          self.dropDownMenu:setOffStage(false)
          self.dropDownMenu.arrX, self.dropDownMenu.arrW = nil, nil -- its back onStage, force it to be arranged
        end
        
        self.dropDownMenu:onValueChange()
        addClickAwayCheck(self.dropDownMenu)
        doArrange = true
      end 
      
    else -- use standard gfx.showmenu
      local menuItems = {} -- build the string for gfx.showmenu : a list of fields separated by '|' , prefix '!' for checked
      for i, option in ipairs(self.options) do 
        if i == self.selectedIndex then table.insert(menuItems, '!' .. option) -- the chosen one
        else table.insert(menuItems, option) -- others
        end
      end
      local str = table.concat(menuItems, '|') -- concat it into a single string
      
      gfx.x, gfx.y = self.dropAnchor.arrX or self.dropAnchor.x, self.dropAnchor.arrY or self.dropAnchor.y
      local rtn = gfx.showmenu(str)
      if rtn > 0 then
        self.selectedIndex = rtn
        if self.text then self.text.str = self.options[self.selectedIndex] end
        if props.onChange then props.onChange(self.selectedIndex, self.options[self.selectedIndex], self) end
      end
    end
  end
  
  container.mouseAway = function(item)
    if self.dropDownMenu then addTimer(self.dropDownMenu,'dropDownMenu',1) end --set mouseAway the button to also start the dropDownMenu mouseAway timer
  end
  
  container.mouseWheel = function(self, wheel_amt)
    if self.selectedIndex then
      local newVal = self.selectedIndex+wheel_amt
      if newVal<=0 then newVal=#self.options end ; if newVal>#self.options then newVal = 1 end -- cycle around the options if out of range
      container.selectedIndex = newVal
      if self.text then self.text.str = self.options[newVal] end
      if props.onChange then props.onChange(container.selectedIndex, container.options[container.selectedIndex],container) end
    end
  end
  
  container.text = {style = 2, align = 4, str = props.options[props.selectedIndex], col = props.text.col or {255,255,255} }
  if props.readout==false then container.text = nil end
  
  return container
end

function El:colPreset(props)
  local swatchShapes = {
          swatch = {size=36, innerRect={x=4, y=4, w=28, h=28, col=props.presetCol}, btnImg='swatch'},
          dot = {size=20, innerRect={x=2, y=2, w=16, h=16, col={0,0,0,0}, maskedCol=props.presetCol, img='circleSwatch_mask'}, btnImg='circleSwatch'} }
  local cfg = swatchShapes[props.presetShape] or swatchShapes.dot
  
  props.w, props.h, props.col = cfg.size, cfg.size, {0,50,150,0}
  local container = self:rect(props)
  local innerRect = El:rect{parent=container, interactive=false, x=cfg.innerRect.x, y=cfg.innerRect.y, w=cfg.innerRect.w, h=cfg.innerRect.h,
    col=cfg.innerRect.col, maskedCol=cfg.innerRect.maskedCol, img=cfg.innerRect.img}
  El:button{parent=container, w=cfg.size, h=cfg.size, img=cfg.btnImg, swatchCol=props.presetCol,
    onMouseDown = function(self)
      if props.doOnMouseDown then props.doOnMouseDown() end
      if props.target then props.target[1], props.target[2], props.target[3] = self.swatchCol[1], self.swatchCol[2], self.swatchCol[3] end
      self.parent.parent.rollerFill.col = self.swatchCol
      doPopulate = true
    end
  }
  return container
end

function El:readout(props)
  props = props or {}
  local container = self:rect(props)
  props.value = props.value or {value=nil} -- value needs to be wrapped in a table so it can be changed withouit breaking the pointer
  
  local unitsStr = props.units and props.units.units -- nil if this readout has no units
  if unitsStr == '' then unitsStr = nil end
  local unitsWidth, marginEater = 0, 0
  if unitsStr then
    local unitsStyle = (props.units.style or props.text.style) + textScaleOffs
    gfx.setfont(unitsStyle)
    unitsWidth = gfx.measurestr(unitsStr)/scaleMult + 14
    marginEater = -8/scaleMult
  end
  local initialStr = props.value.value or props.text.str
  if props.decimals and props.value.value then initialStr = string.format("%."..props.decimals.."f", props.value.value) end
  if props.displayStr then initialStr = props.displayStr(props.value.value) end -- a readout can map its value to a string, e.g. 1/2/3 to S/M/L
  container.valueText = El:rect{parent=container, x=0, y=0, w=-1*unitsWidth - marginEater, h=props.h, r={toEdge, container, 'right', 1},
    text={style=props.text.style, align=props.text.align, str=initialStr, col=props.text.col}, col={255,0,0,0}, interactive=false }
  if unitsStr then
    container.unitsText = El:rect{parent=container, x=marginEater, y=0, w=unitsWidth, h=props.h, flow=true,
      text={style=props.units.style or props.text.style, align=4, str=unitsStr, col=props.units.col}, col={0,0,255,0}, interactive=false }
  end
  
  container.onValueChange = function(self)
    --msg('readout container.onValueChange')
    if self.displayStr then self.valueText.text.str = self.displayStr(self.value.value)
    elseif self.decimals then self.valueText.text.str = string.format("%."..self.decimals.."f", math.Round(self.value.value, self.decimals))
    else self.valueText.text.str = self.value.value
    end
    container:updateValueDependants(); container:addToDirtyZone()
  end
  
  container.doubleClick = props.doubleClick or function(self)
    
    local unitsStr, unitsTitle = '', '' -- readouts don't have to have units
    if self.units and self.units.units then unitsStr, unitsTitle = self.units.units, ' ('..self.units.units..')' end
    local retval, user_input = reaper.GetUserInputs('Enter Value'..unitsTitle, 1, 'Value ('..self.valMin..unitsStr..' to '..self.valMax..unitsStr..'):', self.value.value)
    if retval then
      local newVal = tonumber(user_input)
      if newVal and newVal >= self.valMin and newVal <= self.valMax then
        self.value.value = newVal
        
        if self.valueDependantOf then -- If this readout is dependantOf an element, mark it as disregard in that element's valueDependants and trigger parent's onValueChange
          for i, dependantOf in ipairs(self.valueDependantOf) do
            if dependantOf.el.valueDependants then
              for j, dependant in ipairs(dependantOf.el.valueDependants) do
                if dependant.el == self then dependant.disregard = true break end
              end
            end
            if dependantOf.el.onValueChange then dependantOf.el.onValueChange() end -- Tell the element I'm dependantOf to do onValueChange
          end
        end
        
        self:onValueChange()
      else
        local retry = reaper.ShowMessageBox("Enter a value from "..self.valMin.." to "..self.valMax..", retry?", 'Value out of range', 1)
        if retry == 1 then self:doubleClick() end
      end
    end
    
  end
  return container
end




function El:knob(props)
  props = props or {}
  local dragGearing, mouseWheelGearing = props.dragGearing or 1, props.mouseWheelGearing or 1 
  local container = El:rect{parent=props.parent, x=props.x, y=props.y,  w=props.w, h=props.h, col=props.col or {100,0,0,0}, value=props.value, valMin=props.valMin, valMax=props.valMax,
    decimals=props.decimals, valueDependants = props.valueDependants, ignoreParentClippedHidden = props.ignoreParentClippedHidden, interactive=false}
 
  container.onValueChange = function(dVal, isDrag)

    if dVal==0 and isDrag==true then 
      container.dragCatcher.initDragVal = container.value.value -- reset drag starting value ro current value when dragging but dVal is zero
    end 
    if isDrag~=true then 
      container.dragCatcher.initDragVal = nil -- not a drag, discard any stored drag starting value
      if dVal then container.value.value = math.Clamp(container.value.value + dVal, props.valMin, props.valMax) end
    else 
      dVal = dVal * dragGearing -- is a drag, perhaps rescale for finer input
      local newVal = math.Clamp(container.dragCatcher.initDragVal + dVal, props.valMin, props.valMax)
      container.value.value = newVal
    end
    if container.decimals then container.value.value =  math.Round(container.value.value, container.decimals) end
    container:updateValueDependants()
    
  end
  
  container.dragCatcher = El:rect{parent=container, w=props.w, h=props.h,
    onDrag = function(dX, dY, self)
      local dVal = dX - dY
      container.onValueChange(dVal, true)
    end,
    mouseWheel = function(self, wheel_amt)
      if wheel_amt then container.onValueChange(wheel_amt * mouseWheelGearing, false) end
    end,
    doubleClick = function(self)
      --msg('double clicked a knob dragCatcher')
    end
  }
  
  return container
end




function El:sweepIndicatorKnob(props)
  props = props or {} 
  
  local outerCircle = El:circle{parent=props.parent, x=props.x, y=props.y, flow=props.flow, w=props.circleSize, h=props.circleSize, col=props.colOutline, interactive=false}
  local innerCircle = El:circle{parent=outerCircle, x=2, y=2, w=props.circleSize-4, h=props.circleSize-4, col=props.colBG, interactive=false}
  
  local sweepSize = props.circleSize-8
  local sweepIndicator = El:sweepIndicator{parent=outerCircle, x=4, y=4, w=sweepSize, h=sweepSize, maskImg = props.maskImg or 'sweepIndicator_mask',
    startAngleOffs = props.startAngleOffs, endAngleOffs=props.endAngleOffs, value=props.value, valMin=props.valMin, valMax=props.valMax,
    col=props.colSweep, segmentUnlitCol=props.colBG }
  
  local valueDependants = {{el = sweepIndicator}} -- a table of elements that should update when the readout has a new value (because double click)
  local readout = nil
  if props.readout then -- don't prvide readout props if you don't want a readout
    readout = El:readout{parent=props.parent, x=props.readout.x, y=props.readout.y, w=props.readout.w, h=props.readout.h, flow=props.readout.flow, col = props.colBG, 
      value=props.value, valMin=props.valMin, valMax=props.valMax, decimals = props.decimals, units = props.readout.units,
      text={style=props.text.style, align=6, str=props.text.str, col=props.colSweep}, ignoreParentClippedHidden = props.ignoreParentClippedHidden }
    table.insert(valueDependants, {el = readout})
  end
  
  local knob = El:knob{parent=outerCircle, x=0, y=0, w=props.circleSize, h=props.circleSize, ignoreParentClippedHidden = props.ignoreParentClippedHidden,
    value=props.value, decimals=props.decimals, valMin=props.valMin, valMax=props.valMax, dragGearing = props.dragGearing, mouseWheelGearing = props.mouseWheelGearing, valueDependants = valueDependants}
  return knob, readout
end


function El:dragWheel(props)
  props = props or {}
  local inset, spacing = props.inset or 0, props.grooveSpacing or 6
  props.col, props.shape, props.shapeRounding = props.col or {30,30,30}, 'roundRect', (inset or 1)*2 

  props.onMouseDown = appendToFunc(props.onMouseDown, function(self, mods)
    if not dragStart then self.startX, self.startY = gfx.mouse_x, gfx.mouse_y end -- record these seperately so the wheel graohics can do ungeared movement even when the value does
  end)

  props.onArrange = appendToFunc(props.onArrange, function(self)
    local horizontal = (self.arrW or 0) > (self.arrH or 0)
    self.mouseOverCursor = horizontal and curLeftRight or curUpDown
    self.dragSpan = math.max(horizontal and (self.arrW or 0) or (self.arrH or 0), 1)/scaleMult
  end)

  props.onDrag = appendToFunc(props.onDrag, function(dX, dY, self) -- this particular dragWheel will have is own function to run onDrag, that will be how it does stuff, so that goes first...
    local rawX, rawY = (gfx.mouse_x - self.startX)/scaleMult, (gfx.mouse_y - self.startY)/scaleMult
    self.grooveOffset = (((self.arrW or 0) > (self.arrH or 0)) and rawX or rawY) % spacing -- ...then the dragWheel *graphics* also need to do soemthing onDrag, so move the grooves...
    self:addToDirtyZone()
  end)

  local wheel = self:primitive(props)
  wheel.grooveOffset = 0
  wheel.draw = appendToFunc(wheel.draw, function(self, offsetX, offsetY) -- do the standard El:draw for the wheel element, and then directly draw all this graphics only stuff on top
    if self.offStage == true or self.parentClippedHidden == true or self.flowHidden == true then return end
    local s = scaleMult
    local x,y,w,h = (self.arrX or 0) - (offsetX or 0) + inset*s, (self.arrY or 0) - (offsetY or 0) + inset*s, (self.arrW or 0) - inset*2*s, (self.arrH or 0) - inset*2*s
    if w<=0 or h<=0 then return end
    local horizontal = w>h
    local lit, dark, grooveLight, grooveDark = {255,255,255,180}, {0,0,0}, {255,255,255,60}, {0,0,0,100}

    gfx.dest = drawTarget
    if horizontal then
      local highlightW = toNearestPixel(w/3)
      paintRect(x, y, highlightW, h, {50,50,50}, lit, 0) -- left grad bit
      paintRect(x+highlightW, y, w-highlightW, h, lit, dark, 0) -- right grad bit
    else
      local highlightH = toNearestPixel(h/3)
      paintRect(x, y, w, highlightH, {50,50,50}, lit) -- top grad bit
      paintRect(x, y+highlightH, w, h-highlightH, lit, dark) -- bottom grad bit
    end

    local span = math.floor((horizontal and w or h)/s/spacing) *spacing
    for i = 0, span/spacing - 1 do
      local pos = ((i*spacing + (self.grooveOffset or 0)) % span) *s
      if pos + 2*s <= (horizontal and w or h) then
        if horizontal then paintRect(x+pos, y+2*s, s, h-4*s, grooveDark); paintRect(x+pos+s, y+2*s, s, h-4*s, grooveLight)
        else paintRect(x+2*s, y+pos, w-4*s, s, grooveDark); paintRect(x+2*s, y+pos+s, w-4*s, s, grooveLight)
        end
      end
    end
  end)
  return wheel
end


function El:spinner(props)
  props = props or {}
  local valMin, valMax  = props.valMin or 0, props.valMax or math.huge
  local buttonW = props.buttonW or props.h -- default to square
  local btnCol, btnMouseOverCol, btnTextCol, btnTextMouseOverCol = props.buttonCol or {39,39,37}, props.buttonMouseOverCol or {0,150,100}, props.buttonTextCol or {160,160,160}, props.btnTextMouseOverCol or {255,255,255}
  local value = type(props.value)=='table' and props.value or {value = props.value or valMin}   -- value might be provided in a table, or just as a number
  local container = El:rect{parent=props.parent, x=props.x, y=props.y, flow=props.flow, w=buttonW*2 +props.w, h=props.h, col=props.col or {0,0,0,255}, interactive=false }

  local readout -- forward declaring is weird
  El:button{parent=container, flow=true, w=buttonW, h=props.h, col=btnCol, mouseOverCol=btnMouseOverCol,
    shape='roundRect', shapeRounding=4, text={style=5, align=5, str='-', col=btnTextCol, mouseOverCol=btnTextMouseOverCol},
    onMouseDown = function()
      value.value = math.Clamp(value.value-1, valMin, valMax)
      readout.value.value = value.value
      readout:onValueChange()
      if props.onChange then props.onChange(value.value) end
    end }
  readout = El:readout{parent=container, flow=true, w=props.w, h=props.h, interactive=false,
    col=props.readoutCol or scriptBGcol, value=value, valMin=valMin, valMax=valMax,
    decimals=props.decimals or 0, units=props.units, displayStr=props.displayStr,
    text={style=(props.text and props.text.style) or 2, align=5, col=(props.text and props.text.col) or {200,200,200}} }
  El:button{parent=container, flow=true, w=buttonW, h=props.h, col=btnCol, mouseOverCol=btnMouseOverCol,
    shape='roundRect', shapeRounding=4, text={style=5, align=5, str='+', col=btnTextCol, mouseOverCol=btnTextMouseOverCol},
    onMouseDown = function()
      value.value = math.Clamp(value.value+1, valMin, valMax)
      readout.value.value = value.value
      readout:onValueChange()
      if props.onChange then props.onChange(value.value) end
    end }

  container.value, container.readout = value, readout
  return container
end


function El:sweepIndicator(props)
  props = props or {}
  local segmentUnlitCol = props.segmentUnlitCol or {43,43,43}
  local segmentLitCol = props.col or {256,128,0,255}
  local w, h = props.w or 18, props.h or 18
  local r, cx, cy = w/2, h/2, math.min(w, h) / 2  -- width, height and radius of a circle that fills the element
  local startAngleOffs = (props.startAngleOffs or 0) * math.pi / 180  -- convert degrees to radians
  local endAngleOffs = (props.endAngleOffs or 0) * math.pi / 180  -- convert degrees to radians
  props.value = props.value or {value=0.5} -- value is in a table so its value can be changed without breaking the pointer
  local container = El:rect{parent=props.parent, x=props.x, y=props.y,  w=w, h=h, col=segmentLitCol, maskImg=props.maskImg, 
    value = props.value, valMin=props.valMin or 0, valMax=props.valMax or 1, interactive=false}
  
  --five static segments (bottom-left, left, top, right, bottom-right) with centres at (cx, cy)
  local segBL = {coords={{cx,cy}, {cx-r,cy+r}, {cx,cy+r}},   col=segmentUnlitCol}
  local segL  = {coords={{cx,cy}, {cx-r,cy+r}, {cx-r,cy-r}}, col=segmentUnlitCol}
  local segT  = {coords={{cx,cy}, {cx-r,cy-r}, {cx+r,cy-r}}, col=segmentUnlitCol}
  local segR  = {coords={{cx,cy}, {cx+r,cy-r}, {cx+r,cy+r}}, col=segmentUnlitCol}
  local segBR = {coords={{cx,cy}, {cx+r,cy+r}, {cx,cy+r}},   col=segmentUnlitCol}
  --the variable poly that does the bit where the angle is less than a whole segement
  local segVariEnd = {coords={{cx,cy}, {cx,cy+r}, {cx,cy+r}}, col=segmentLitCol}
  --second variable poly for the starting partial segment (from startAngleOffs to first complete segment)
  local segVariStart = {coords={{cx,cy}, {cx,cy+r}, {cx,cy+r}}, col=segmentLitCol}
  container.segments = {segBL, segL, segT, segR, segBR, segVariEnd, segVariStart} -- where the five static segments are indexed in order
  
  container.onValueChange = function(self)
    --msg('sweepIndicator onValueChange')
    local segs = self.segments
    local displayVal = (self.value.value - self.valMin) / (self.valMax - self.valMin) -- remap value to be from 0 to 1
    segVariEnd.col, segVariStart.col = self.col or segmentLitCol, self.col or segmentLitCol
    local angleRange = 2 * math.pi - startAngleOffs - endAngleOffs
    local v = startAngleOffs + (displayVal * angleRange)
    local segBoundaries = {0, math.pi/4, 3*math.pi/4, 5*math.pi/4, 7*math.pi/4, 2*math.pi} -- a table of the angle (in radians) boundaries of each fixed segemnt
    for i = 1, 5 do segs[i].col = segmentUnlitCol end -- set the fixed segments to unlit
    
    local endAngle = 2 * math.pi - endAngleOffs
    for i = 1, 5 do -- iterate full segements and light them if they're wholey between v and startAngle, and haven't been cut off by endAngle
      if startAngleOffs <= segBoundaries[i] and v >= segBoundaries[i+1] and segBoundaries[i+1] <= endAngle then
        segs[i].col = self.col or segmentLitCol
      end
    end
    
    local targetBoundary = v -- when no segements are lit, the top boundary is v itself
    for i = 1, 5 do -- iterate boundaries to find the first boundary of the first segment that will be lit when the indicator is full (i.e. when v is at engAngle)
      if startAngleOffs <= segBoundaries[i] and endAngle >= segBoundaries[i+1] then
        targetBoundary = segBoundaries[i]
        break
      end
    end
    
    local function angleToContainerEdge(angle) -- returns vertex {x,y} on the container edge based on which segment the angle is within
      local dx, dy = -math.sin(angle), math.cos(angle)
      if angle < segBoundaries[2] then return {cx + dx * (r / dy), cy + r} -- its on the bottom edge
      elseif angle < segBoundaries[3] then -- its on the left edge
        return {cx - r, cy + dy * (r / -dx)}
      elseif angle < segBoundaries[4] then -- its on the top edge
        return {cx + dx * (-r / dy), cy - r}
      elseif angle < segBoundaries[5] then -- its on the right edge
        return {cx + r, cy + dy * (r / dx)}
      else return {cx + dx * (r / dy), cy + r} -- its on the bottom edge
      end
    end
    
    --place segVariStart, the fist variable poly
    if v < targetBoundary then -- v is so low that there are no lit segements. segVariEnd will draw this bit, segVariStart can be hidden (sent far away)
      segVariStart.coords = { {10000,10000} , {10000,10000} , {10000,10000} }
    else -- set segVariStart between the start offset and the first lit segment
      segVariStart.coords[1] = segVariEnd.coords[1] -- anyone know the centre coord? Ah, thanks segVariEnd
      segVariStart.coords[2] = angleToContainerEdge(startAngleOffs)
      segVariStart.coords[3] = angleToContainerEdge(targetBoundary)
    end
    
    --place segVariEnd, the second variable poly
    local boundaryBeforeV = startAngleOffs  -- the lowest that the first segement could be is the startAngleOffs, so start there
    for i = #segBoundaries, 1, -1 do -- iterate the segment boundaries backwards to fins the first boundary that v follows, or startAngleOffs if it gets that far
      if v >= segBoundaries[i] then
        boundaryBeforeV = math.max(segBoundaries[i], startAngleOffs)
        break
      end
    end
    segVariEnd.coords[2] = angleToContainerEdge(boundaryBeforeV)
    segVariEnd.coords[3] = angleToContainerEdge(v)
    
    self:addToDirtyZone() -- dirty self so the sweep actually re-blits
  end


  container.onReaperChange = function(self) self:onValueChange() end


  container.draw = function(self, offsetX, offsetY)
    offsetX, offsetY = offsetX or 0, offsetY or 0 -- draw offset (e.g. dirtyZone origin)

    local scaledMaskImg = scaleToDrawImg(self.maskImg) -- adds _150 or _200 to name
    local maskImg = getImage(scaledMaskImg) -- get the index
    local maskW, maskH = gfx.getimgdim(maskImg)

    local buf, j = nil, buffIdx.imgOffset

    while buf == nil do -- find the next empty buffer and assign
      if j >= buffIdx.trackNoteLo then error('ran out of image buffers ('..buffIdx.imgOffset..' to '..(buffIdx.trackNoteLo-1)..') for the sweep indicator mask') end  -- fail loudly
      local h,w = gfx.getimgdim(j)
      if h==0 and w==0 then buf=j; break end
      j = j+1
    end

    --msg(' using buffer '..buf..' at '..self.arrW..' x '..self.arrH)
    gfx.setimgdim(buf, self.arrW, self.arrH) -- create the buffer for this mask.
    gfx.dest = buf
    
    for i, seg in ipairs(self.segments) do -- iterate my segments and draw them as gfx.triangles to buf

      setCol(seg.col)
      gfx.a2=0 --setCol will have set an alpha, buit we there needs to not be one
      local passList = {} -- make a table of the coords with scaleMult applied
      for i,v in pairs(seg.coords) do
        table.insert(passList, (v[1]*scaleMult))
        table.insert(passList, (v[2]*scaleMult))
      end
      --msg('gfx.triangle '..i..', to coords '..passList[1]..' '..passList[2]..' '..passList[3]..' '..passList[4]..' '..passList[5]..' '..passList[6])
      gfx.triangle(table.unpack(passList))
    end
    
    gfx.mode = 3 -- set up to blit into buf with mode 3 (+1 for additive blend, +2 to disable source alpha)

    gfx.blit(maskImg, 1, 0, 0, 0, maskW, maskH, 0, 0, self.arrW, self.arrH)
    gfx.mode, gfx.dest = 0, drawTarget -- reset gfx.mode, blit to drawTarget
    local scrollY = 0
    if self.scrollParentY and not drawingScrollBuffer then scrollY = self.scrollParentY.scrollY end -- drawingScrollBuffer is a boolean whether this element is being drawn to a scrollBuffer
    gfx.blit(buf, 1, 0, 0, 0, self.arrW, self.arrH, self.arrX - offsetX, self.arrY + scrollY - offsetY, self.arrW, self.arrH) -- n.b. offsetX/offsetY is the dirtyZone's origin)
    --msg('blit buf '..buf..', at '..self.arrW..' '..self.arrH..' '..maskW..' '..maskH)
    gfx.setimgdim(buf,0,0) -- clear the buf buffer. 
    
  end
  
  return container
end


function VAL2DB(val) -- convert linear value to dB
  if val == nil or val <= 0 then return -145 end
  return 20 * math.log(val, 10)
end


function sendVol_to_value(vol)
  local centerslider = reaper.DB2SLIDER(0.0)
  local volslider = reaper.DB2SLIDER(VAL2DB(vol))
  local ang
  if centerslider < 1000.0 then
    if volslider < centerslider then ang = math.max((volslider-centerslider)/centerslider, -1.0)   
    else ang = (volslider-centerslider)/(1000-centerslider)
    end
  else ang = math.max(-1.0, math.min(volslider / 500.0 - 1,1.0))
  end
  return (ang + 1.0) / 2.0
end


function El:cableChunk(props)
  props = props or {}
  props.chanIdx = props.parent.chanIdx or 0
  
  props.onValueChange = function(dVal, self, isDrag, reset)
    
    if not (self and dVal) then return end
    if not firstSelectedTrack then return end
    if floatPanelAnchor.offStage==true then floatPanelAnchor:setOffStage(false) end

    floatPanelMute.offStage = (self.parent.cableType == 'master') -- I am the bool ninja
    
    local function processDragValue(currentdB)
      if dVal==0 and isDrag==true then  self.initDragVal = currentdB end -- reset drag starting value to current value when dragging but dVal is zero
      if isDrag~=true then self.initDragVal = nil -- not a drag, discard any stored drag starting value
      else dVal = dVal*0.1 -- is a drag, rescale for finer input
      end
      local draggedVal = math.Clamp(((self.initDragVal or currentdB) + dVal), -145, 12)
      if reset == true then draggedVal = 0 end
      return (10^(draggedVal / 20)) -- convert back to linear
    end
    
    if self.parent.cableType=='master' then -- master / parent cable
      local _, vol = reaper.GetTrackUIVolPan(firstSelectedTrack)
      local voldB = 20 * math.log(vol, 10)
      local rangedVal = processDragValue(voldB)
      
      reaper.SetTrackUIVolume(firstSelectedTrack, rangedVal, false, false, 0)
      floatPanel:onReaperChange(self.parent, 'master', 0, rangedVal, props.maskedCol or {255,128,255,255}, 0)
      
    elseif self.parent.thisSendTrack and self.parent.idx then -- send cable
      local _, sendLevel = reaper.GetTrackSendUIVolPan(firstSelectedTrack, self.parent.idx)
      local sendLeveldB = 20 * math.log(sendLevel, 10)
      local rangedVal = processDragValue(sendLeveldB)
      
      reaper.SetTrackSendUIVol(firstSelectedTrack, self.parent.idx, rangedVal, 0)
      floatPanel:onReaperChange(self.parent, 'send', self.parent.idx, rangedVal, props.maskedCol or {255,128,255,255}, props.chanIdx)
      
    elseif self.parent.thisReceiveTrack and self.parent.idx then -- receive cable
      local _, receiveLevel = reaper.GetTrackReceiveUIVolPan(firstSelectedTrack, self.parent.idx)
      local receiveLeveldB = 20 * math.log(receiveLevel, 10)
      local rangedVal = processDragValue(receiveLeveldB)
      
      reaper.SetTrackSendInfo_Value(firstSelectedTrack, -1, self.parent.idx, 'D_VOL', rangedVal)
      floatPanel:onReaperChange(self.parent, 'receive', self.parent.idx, rangedVal, props.maskedCol or {255,128,255,255}, props.chanIdx)
    end
  end
  
  props.onMouseDown = function(self, mods)
    if mods and mods.ctrl and mods.shift then
      --msg('ctrl shift click on cable chunk')
    elseif mods and mods.shift then
      --msg('shift click on cable chunk')
      
      if self.parent.cableType == 'master' and allowMasterParentDrag==1 then -- borrow 'Allow drag enable/disable of the master/parent send' preference to allow shift-click to disable master send
        reaper.Undo_BeginBlock()
        reaper.SetMediaTrackInfo_Value(firstSelectedTrack, 'B_MAINSEND', 0)
        reaper.Undo_EndBlock('Disable Master/Parent send', 1) -- assume its a disable, because the cable existed to be clicked
        doPopulate = true
        
      elseif self.parent.thisSendTrack and self.parent.idx then
        local isMute = reaper.GetTrackSendInfo_Value(firstSelectedTrack, 0, self.parent.idx, 'B_MUTE')
        reaper.Undo_BeginBlock()
        reaper.SetTrackSendInfo_Value(firstSelectedTrack, 0, self.parent.idx, 'B_MUTE', 1-isMute)
        reaper.Undo_EndBlock('Toggle send mute', 1)
        doPopulate = true
        
      elseif self.parent.thisReceiveTrack and self.parent.idx then -- its a receive, toogle its mute
        local isMute = reaper.GetTrackSendInfo_Value(firstSelectedTrack, -1, self.parent.idx, 'B_MUTE')
        reaper.Undo_BeginBlock()
        reaper.SetTrackSendInfo_Value(firstSelectedTrack, -1, self.parent.idx, 'B_MUTE', 1-isMute)
        reaper.Undo_EndBlock('Toggle receive mute', 1)
        doPopulate = true
      end
      
    elseif mods and mods.alt then -- alt-click to delete
    
      --msg('alt click on cable chunk')
      if self.parent.thisSendTrack and self.parent.idx then
        reaper.Undo_BeginBlock()
        reaper.RemoveTrackSend(firstSelectedTrack, 0, self.parent.idx)
        reaper.Undo_EndBlock('Delete track send', 1)
        doPopulate = true
      elseif self.parent.thisReceiveTrack and self.parent.idx then
        reaper.Undo_BeginBlock()
        reaper.RemoveTrackSend(firstSelectedTrack, -1, self.parent.idx) -- -1 is a recive 
        reaper.Undo_EndBlock('Delete track receive', 1)
        doPopulate = true
      end
      
    else -- else no modifier keys
      --msg('unmodified click on cable chunk')
      if floatPanelAnchor.parent ~= self.parent then
        props.onValueChange(0, self, false) -- floatPanel is not attached to this cable, send it a zero value to get things rolling
      end
    end
  end
  
  props.onDrag = function(dX, dY, self)
    local dragVal = dX - dY
    props.onValueChange(dragVal, self, true)
  end
  
  props.mouseWheel = function(self, wheel_amt)
    if allowCableMousewheel~=0 then props.onValueChange(wheel_amt, self, false) end
  end
  
  props.doubleClick = function(self) -- reset the value
    --msg('cableChunk double click')
    props.onValueChange(0, self, false, true)
  end
  
  props.onDragOver = props.onDragOver or function(self) -- something else drags over me
    
    if self.parent.thisSendTrack then
      --msg('cableChunk drag over, send track')
      local existingSendsCount = reaper.GetTrackNumSends(dropSource.track, 0)
      dropTargetDeleteSend, dropTargetDeleteReceive, dropTargetDisableMaster = nil, nil, nil
      for i = 0, existingSendsCount -1 do
        if reaper.GetTrackSendInfo_Value(dropSource.track, 0, i, 'P_DESTTRACK') == self.parent.thisSendTrack then
          dropTargetDeleteSend = i
          if self.parent.remove.img == nil then 
            self.parent.remove.img = 'remove'
            self.parent.remove.imgIdx = nil
          end
          break
        end
      end
    
    elseif self.parent.thisReceiveTrack then
      local existingReceivesCount = reaper.GetTrackNumSends(dropSource.track, -1)
      --msg('cableChunk drag over, receive track '..existingReceivesCount)
      dropTargetDeleteSend, dropTargetDeleteReceive = nil, nil
      for i = 0, existingReceivesCount -1 do
        if reaper.GetTrackSendInfo_Value(dropSource.track, -1, i, 'P_SRCTRACK') == self.parent.thisReceiveTrack then
          dropTargetDeleteReceive = i
          if self.parent.remove.img == nil then 
            self.parent.remove.img, self.parent.remove.imgIdx = 'remove', nil
          end
          break
        end
      end
      
    else 
      --msg('cableChunk drag over, master send')
      if allowMasterParentDrag==1 and reaper.GetMediaTrackInfo_Value(dropSource.track, 'B_MAINSEND')==1 then -- master parent is on
        dropTargetDisableMaster = true
        if self.parent.remove.img == nil then 
          self.parent.remove.img, self.parent.remove.imgIdx = 'remove', nil
        end
      end
    end
    
  end

  props.onDragRelease = props.onDragRelease or function(self)
    --msg('cableChunk drag release')
    if dropTargetDisableMaster == true then
      reaper.Undo_BeginBlock()
      reaper.SetMediaTrackInfo_Value(dropSource.track, 'B_MAINSEND', 0)
      reaper.Undo_EndBlock('Remove track send',1)
    end
    if dropTargetDeleteSend~=nil or dropTargetDeleteReceive~=nil then
      reaper.Undo_BeginBlock()
      if dropTargetDeleteSend then reaper.RemoveTrackSend(dropSource.track, 0, dropTargetDeleteSend) end
      if dropTargetDeleteReceive then reaper.RemoveTrackSend(dropSource.track, -1, dropTargetDeleteReceive) end
      reaper.Undo_EndBlock('Disable Master/Parent send',1)
    end
    doPopulate = true
    gfx.setcursor(curArrow)
  end
  return self:rect(props)
end

function trackCableAnchor(track) -- returns the screen-space Y of the center of for any track strip, and whether its on the scrolling or pinned drawBlock
  if not reaper.ValidatePtr(track, 'MediaTrack*') then return nil end
  local strip = trackContainer and trackContainer.stripByTrack and trackContainer.stripByTrack[track] -- get the strip by its track pointer
  if strip then 
    if strip.drawBlock ~= drawBlockIndex.pinned and strip.centerY then -- scrolling track. Need to turn its its content-space centerY into screen-space
      return (trackContainer.arrY or 0) + strip.centerY + (trackContainer.scrollY or 0) - (10*scaleMult), 'content' -- 10 is half a socket height, to top-anchor the 20px socket/cable end
    elseif strip.drawBlock == drawBlockIndex.pinned and strip.arrY and strip.cachedTcpH then -- pinned track: strip.arrY is already screen-space
      return strip.arrY + math.floor(0.5*strip.cachedTcpH) - (10*scaleMult), 'pinned' -- +10 is half a socket height
    end
    return nil, (strip.drawBlock == drawBlockIndex.pinned and 'pinned') or 'content' -- track has got a strip but no centerY/arrY value, return nil and get it next time
  end
  return nil -- no strip for this track
end


function anchorBlock(track) -- which buffer this track's cable end belongs to
  local _, blk = trackCableAnchor(track)
  return blk or 'content'
end


function Cable(props)
  
  local cableCol = props.cableCol or {129,137,137}
  local cellSize = 20*scaleMult -- we drifted into a pixel scaled content-space because of all the screen position reading, so that's all mixed into to other stuff like this. Sorry.
  local cableStyle = props.cableStyle or {prefix='mask_cable_'}
  local prefix = cableStyle.prefix
  local cableTile = cableStyle.tile or false 
  local startY, endY = props.startY or 0, props.endY or 0
  local inverted
  if props.forceInverted ~= nil then inverted = props.forceInverted
  else inverted = not (startY < endY) end
  local cableTop, cableHeight
  if inverted ~= true then cableTop, cableHeight = startY, endY-startY + cellSize
  else cableTop, cableHeight = math.min(startY,endY), math.abs(startY-endY) + cellSize end
  
  local containerRBorder = 8
  local container = El:rect{parent=props.parent, x=(props.x or 0)+(props.w*-1) - containerRBorder, scaledY=cableTop, w=(props.x or 0) - containerRBorder, scaledH=cableHeight,
    l={toEdge, canvas, 'right', 1}, r={toEdge, canvas, 'right', 1}, col = {0,0,0,0}, cableType=props.cableType or nil,
    thisSendTrack=props.thisSendTrack, thisReceiveTrack=props.thisReceiveTrack, chanIdx=props.chanIdx or 0, idx=props.idx, interactive=false, ignoreParentClippedHidden=true }
 
  container.dstTrack = props.thisSendTrack or props.thisReceiveTrack or props.masterDstTrack -- the destination of this cable
  container.srcYOffset, container.dstYOffset = props.srcYOffset or 0, props.dstYOffset or 0 -- so I can do little up/down offsets to spread out cable bundles
  container.fallbackStartY, container.fallbackEndY = startY, endY -- store as fallbacks if a track anchor can't be read
  container.pinnedFlipper = props.pinnedFlipper -- a special cable case for a pinned track anchor where the other end is on the scrolling drawBlock, so may scroll to above/below the pinned anchor, causing its dierction to need to flip
  
  container.onArrange = function(self) 
    local isPinned = (self.drawBlock == drawBlockIndex.pinned)
    local scroll = isPinned and 0 or ((self.scrollParentY and self.scrollParentY.scrollY) or 0)
    
    local function localY(track, yOffset, fallbackY) -- get the track's screen-space center, but measured relative to THIS bit's parent coordinates
      if not track then return fallbackY end
      local anchorY, blk = trackCableAnchor(track) -- keep both returns; `x and f()` would truncate blk to nil
      if not anchorY then return fallbackY end
      local y = anchorY - (self.parent.arrY or 0) - scroll + (yOffset or 0)
      if self.pinnedFlipper and blk == 'content' and y < (self.parent.arrH or 0) then -- scrolling end has gone under the pinned band...
        y = -cellSize -- ...so treat it as off the top of the screen: the cable flips up and off, instead of routing inside the pinned area
      end
      return y
    end
    
    local startY = localY(firstSelectedTrack, self.srcYOffset, self.fallbackStartY)
    local endY = localY(self.dstTrack, self.dstYOffset, self.fallbackEndY)
    if not (startY and endY) then return end
    local cableTop, cableHeight
    if startY<endY then cableTop, cableHeight = startY, endY-startY+cellSize
    else cableTop, cableHeight = endY, startY - endY + cellSize end
    self.scaledY, self.scaledH = cableTop, cableHeight
    self.arrY, self.arrH = (self.parent.arrY or 0) + cableTop, cableHeight -- set arrY,arrH directly because onArrange runs after the normal arrange stuff
    if self.pinnedFlipper then -- calculate whether to flip the cable beause the scrolling end has crossed over the pinned end
      local isInverted = not (startY < endY)
      if isInverted ~= self.invState then
        self.invState = isInverted
        for _, child in ipairs(self.children) do
          if child.orientInv ~= nil then child:setOffStage(child.orientInv ~= isInverted) end
        end
      end
    end
  end

  local function addChunks(isInverted) -- build the cable chunks
    local function addChunk(chunkProps) chunkProps.parent = container; chunkProps.maskedCol = cableCol; chunkProps.tile = cableTile; chunkProps.orientInv = isInverted; return El:cableChunk(chunkProps) end
    local endImg = (props.cableReverse~=true) and 'h_arrow' or 'h_bowl'
    if isInverted ~= true then --line goes down
      addChunk{x=0, y=0, h=20, w=28, img=prefix..'corner_rd_grad' }
      addChunk{x=6, y=20, w=8, h=-20, b={toEdge, container, 'bottom', 1}, img=prefix..'v' }
      addChunk{x=0, y=-20, w=20, h=20, t={toEdge, container, 'bottom', 1}, img=prefix..'corner_ru' }
      addChunk{flow=true, x=0, y=6, h=8, w=-10, r={toEdge, container, 'right', 1}, img=prefix..'h' }
      addChunk{flow=true, x=0, y=-6, w=10, h=20, img=prefix..endImg }
    else --line goes up
      addChunk{x=0, y=0, h=20, w=20, img=prefix..'corner_rd' }
      addChunk{x=20, y=6, h=8, w=-10, r={toEdge, container, 'right', 1}, img=prefix..'h' }
      addChunk{flow=true, x=0, y=-6, w=10, h=20, img=prefix..endImg }
      addChunk{x=6, y=20, w=8, h=-20, b={toEdge, container, 'bottom', 1}, img=prefix..'v' }
      addChunk{x=0, y=0, w=(props.cableReverse~=true) and 28 or 30, h=20, t={toEdge, container, 'bottom', 1}, img=prefix..'corner_ru_grad' }
    end
  end

  if props.pinnedFlipper then -- its schrodinger's cable
    addChunks(false); addChunks(true) -- build both directions
    container.invState = inverted
    for _, child in ipairs(container.children) do
      if child.orientInv ~= nil then child.offStage = (child.orientInv ~= inverted) end -- offStage the inactive cable direction
    end
  else
    addChunks(inverted)
  end

  
  container.remove = El:rect{parent=container, x=0, y=-10, t={toEdge, nil, 'parentBottom', 0.5}, w=20, h=20, img=nil, interactive=false}
  
  container.cablePrefix = prefix -- store my current style prefix in container so onReaperChange can poke it in place
  container.onReaperChange = function(self) -- do your colour and style
    if self.cableType=='master' then return end -- master/parent cable styling is static
    local routingType = self.thisSendTrack and 'send' or (self.thisReceiveTrack and 'receive' or nil)
    if not routingType or self.idx==nil then return end
    if not reaper.ValidatePtr(firstSelectedTrack, 'MediaTrack*') then return end
    local newCol, newStyle = getCableColStyle(routingType, self.idx, self.thisSendTrack or self.thisReceiveTrack)
    if not (newCol and newStyle) then return end
    local newPrefix, newTile = newStyle.prefix, newStyle.tile or false
    for _, child in ipairs(self.children) do
      if child.maskedCol and child.img then -- a cable chunk (the 'remove' marker has no maskedCol)
        if self.cablePrefix and child.img:sub(1, #self.cablePrefix) == self.cablePrefix then -- swap the style prefix while keeping each chunk's own suffix
          local newImg = newPrefix .. child.img:sub(#self.cablePrefix + 1)
          if child.img ~= newImg then child.img, child.imgIdx, child.measuredImgW, child.measuredImgH = newImg, nil, nil, nil end
        end
        child.maskedCol, child.tile = newCol, newTile
        child:addToDirtyZone()
      end
    end
    self.cablePrefix = newPrefix
  end
  return container
end


cableStyles = {
               {name='Normal', prefix='mask_cable_'}, 
               {name='Thin', prefix='thin_mask_cable_'}, 
               {name='Thick', prefix='thick_mask_cable_'}, 
               {name='Hollow', prefix='hollow_mask_cable_'},
               {name='Dotted', prefix='dotted_mask_cable_', tile=true},
               {name='Braided', prefix='braided_mask_cable_', tile=true},
               {name='Faint', prefix='faint_mask_cable_'},
               {name='Dashed', prefix='dashed_mask_cable_', tile=true}
               }

function getCableColStyle(routingType, idx, track)
  local category = (routingType == 'send') and 0 or -1 -- category is <0 for receives, 0=sends, >0 for hardware outputs
  local chanIdx = reaper.GetTrackSendInfo_Value(firstSelectedTrack, category, idx, 'I_DSTCHAN') & 0x3FF -- find if send destination is channel 3 or higher
  local isMuted = reaper.GetTrackSendInfo_Value(firstSelectedTrack, category, idx, 'B_MUTE') -- find if send/receive is muted
  local srcChan = reaper.GetTrackSendInfo_Value(firstSelectedTrack, category, idx, 'I_SRCCHAN')
  local midiFlags = reaper.GetTrackSendInfo_Value(firstSelectedTrack, category, idx, 'I_MIDIFLAGS')
  local isMidiOnly = (srcChan == -1 and (midiFlags & 31) ~= 31) -- srcChan -1 = audio disabled, midiFlags low 5 bits != 31 = MIDI not disabled
  local cableCol, cableStyle, useCustomCol
  if isMidiOnly then -- MIDI-only
    useCustomCol = cableUseCCol[routingType..'Midi']
    if routingType == 'send' then cableCol, cableStyle = cableCols.sendMidi, cableStyles[cableStyleAssign['sendMidi']]
    else cableCol, cableStyle = cableCols.receiveMidi, cableStyles[cableStyleAssign['receiveMidi']]
    end
  elseif isMuted == 1 then -- muted
    useCustomCol = cableUseCCol[routingType..'Mute']
    if routingType == 'send' then cableCol, cableStyle = cableCols.sendMute, cableStyles[cableStyleAssign['sendMute']]
    else cableCol, cableStyle = cableCols.receiveMute, cableStyles[cableStyleAssign['receiveMute']]
    end
  elseif chanIdx >= 2 then -- channel 3+
    useCustomCol = cableUseCCol[routingType..'3plus']
    if routingType == 'send' then cableCol, cableStyle = cableCols.send3plus, cableStyles[cableStyleAssign['send3plus']]
    else cableCol, cableStyle = cableCols.receive3plus, cableStyles[cableStyleAssign['receive3plus']]
    end
  else -- a normal cable
    useCustomCol = cableUseCCol[routingType]
    if routingType == 'send' then cableCol, cableStyle = cableCols.send, cableStyles[cableStyleAssign['send']]
    else cableCol, cableStyle = cableCols.receive, cableStyles[cableStyleAssign['receive']]
    end
  end
  if useCustomCol==1 and track then
    local trackCustomCol = getTrackCustomColor(track)
    if trackCustomCol then cableCol = {trackCustomCol[1], trackCustomCol[2], trackCustomCol[3]} end
  end
  return cableCol, cableStyle, chanIdx
end

addToRecentSendTargets =function(track)

  --msg('adding a track to recentSendTargets')
  local popularSends = findPopularSends()
  for i, v in ipairs(popularSends) do
    if v.track == track then return nil end -- there's already a shortcut to this track in the popular list, its not helpful to also be in the recent list
  end
  
  if recentSendTargets == nil then recentSendTargets = {} end
  for i = #recentSendTargets, 1, -1 do
    if recentSendTargets[i]==track then table.remove(recentSendTargets, i) end -- remove an older entry of the same track if its already there
  end
  table.insert(recentSendTargets, track)
  while #recentSendTargets > maxRecentSendTargets.value do table.remove(recentSendTargets, 1) end --trim the oldest entry if the table size has exceeded maxRecentSendTargets
end

findPopularSends = function(sourceTrack)
  local trackReceiveCounts = {}
  for i = 0, reaper.CountTracks(0) - 1 do -- iterate tracks counting the receives
    local track = reaper.GetTrack(0, i)
    if track ~= sourceTrack then
      local receiveCount = reaper.GetTrackNumSends(track, -1) -- -1 for receives
      if receiveCount > 0 then
        table.insert(trackReceiveCounts, {track = track, count = receiveCount})
      end
    end
  end
  table.sort(trackReceiveCounts, function(a, b) return a.count > b.count end) -- sort by count field
  local trimmedTrackReceiveCounts = {}
  for i = 1, math.min(#trackReceiveCounts, maxPopularSends.value) do table.insert(trimmedTrackReceiveCounts, trackReceiveCounts[i]) end -- trim to maxPopularSends 
  return trimmedTrackReceiveCounts
end

findLongestTrackName = function(tableOfTracks)
  local longest = 0
  for i, track in ipairs(tableOfTracks) do
    local t=track; if type(track)=='table' then t=track.track end 
    if reaper.ValidatePtr(t, 'MediaTrack*')==true then
      local _, trackName = reaper.GetTrackName(t)
      local thisLength = gfx.measurestr(trackName or '')
      if thisLength > longest then longest = thisLength end
    end
  end
  return longest
end


function El:socket(props)

  props = props or {}

  props.w, props.h = 20, 20
  props.iType = 3
  local imgSuffix = ''
  if props.mirrorImages==true then imgSuffix='_mirror' end
  props.img = (props.img or 'socket')..imgSuffix
  props.col = {0,0,0,0}

  if props.chan34==true then 
    props.img = 'socket_34'..imgSuffix
    props.w = 24
    if props.mirrorImages==true then props.x = props.x+4 end
  end
  
  if props.midi==true then 
    props.img = 'socket_midi'..imgSuffix
    props.w = 24
    if props.mirrorImages==true then props.x = props.x+4 end
  end
  
  props.onReaperChange = function(self)
    if reaper.ValidatePtr(self.track, 'MediaTrack*')==true and reaper.IsTrackSelected(self.track)==true then
      if self.img~='socket_selected'..imgSuffix then
        self.img, self.imgIdx = 'socket_selected'..imgSuffix, nil
      end
    else
      if self.img == 'socket_selected'..imgSuffix then
        self.img, self.imgIdx = 'socket'..imgSuffix, nil
      end
    end
  end
  
  props.onDrag = function(dX, dY, self)
 
    dropSource = self -- don't forget that dropSource is a temporary global
    dropTarget = nil 
    reaper.SetTrackSelected(props.track, true) -- ensure that the source track isn't unselected
    if linksPanel and showLinks~=0 and linksPanel.offStage==true then linksPanel:buildLinks(props.track); linksPanel:setOffStage(false) end 
    if floatPanelAnchor.offStage~=true then floatPanelAnchor:setOffStage(true) end -- socket ondrag should hide the float panel
    
    additionalSourceTracks = {} -- make a table of selected tracks that are NOT the source track, to receive simplified behaviour onDragRelease
    for i = 0, reaper.CountSelectedTracks(0) - 1 do
      local track = reaper.GetSelectedTrack(0, i)
      if track ~= props.track then table.insert(additionalSourceTracks, track) end
    end
    
    for _,drawBlock in pairs(els) do
    for j,k in pairs(drawBlock) do
      local scrollY = 0
      if k.scrollParentY then scrollY = k.scrollParentY.scrollY end
      local x, y, w, h = k.arrX or k.x or 0, (k.arrY or k.y or 0) + scrollY, k.arrW or k.w or 0, k.arrH or k.h or 0
      if (k.onDragOver or k.onDragRelease) and k.interactive~=false
          and gfx.mouse_x > x and gfx.mouse_x < x+w 
          and gfx.mouse_y > y and gfx.mouse_y < y+h then
        k:onDragOver(k)
        dropTarget = k
        break
      else
        local targetImgSuffix=''

        if k.mirrorImages==true then targetImgSuffix='_mirror' end
        if k.img == 'socket_highlight'..targetImgSuffix or k.img == 'socket_remove'..targetImgSuffix then 
          k.img, k.imgIdx = 'socket'..targetImgSuffix, nil 
          k:addToDirtyZone() -- reverted to plain socket, repaint it
        end
        if k.img == 'socket_highlight_34'..targetImgSuffix then k.img, k.imgIdx = 'socket_34'..targetImgSuffix, nil; k:addToDirtyZone() end
        if k.img == 'socket_highlight_midi'..targetImgSuffix then k.img, k.imgIdx = 'socket_midi'..targetImgSuffix, nil; k:addToDirtyZone() end
        if k.img == 'remove' then k.img, k.imgIdx = nil, nil; k:addToDirtyZone() end-- a cable with a remove marker
        if k.onDragAway then k:onDragAway() end
      end
    end
    end

    -- cursor changes --
    local cursor = jackDownRight -- going to change to right facing jack unless more conditions are met
    if dropTarget then  
      if dropTarget.img == 'socket_remove' or dropTarget.img == 'socket_remove_mirror' or (dropTarget.parent.remove and dropTarget.parent.remove.img == 'remove') then cursor = curScissors 
      elseif dropTarget.inLinksPanel then cursor = jackDownLeft
      end
    end
    gfx.setcursor(0, cursor)
    
  end

  
  props.onDragOver = function(self)

    local existingSendsCount = reaper.GetTrackNumSends(dropSource.track, 0)
    local uniqueSend, enableMaster = true, false
    dropTargetDelete = nil
    
    local masterParentTrack = reaper.GetParentTrack(dropSource.track) or reaper.GetMasterTrack(0)
    if self.track == masterParentTrack and allowMasterParentDrag==1 then -- you're dragging over the socket of firstSelectedTrack's master/parent
      if reaper.GetMediaTrackInfo_Value(dropSource.track, 'B_MAINSEND')==1 then -- master parent is on
        dropTargetDelete = 'master'
        self.img, self.imgIdx = 'socket_remove'..imgSuffix, nil
      else -- master parent is off
        self.img, self.imgIdx = 'socket_highlight'..imgSuffix, nil
        self.enableMaster = true
      end
      uniqueSend = false
    else
      for i = 0, existingSendsCount -1 do
        if reaper.GetTrackSendInfo_Value(dropSource.track, 0, i, 'P_DESTTRACK') == self.track then
          dropTargetDelete = i
          self.img, self.imgIdx = 'socket_remove'..imgSuffix, nil
          uniqueSend = false
          break
        end
      end
    end
    if uniqueSend == true and self.track ~= dropSource.track then
      self.img = 'socket_highlight'..imgSuffix
      if self.chan34==true then self.img = 'socket_highlight_34'..imgSuffix end
      if self.midi==true then self.img = 'socket_highlight_midi'..imgSuffix end
      self.imgIdx = nil
      if self.chan34~=true and props.flyout==nil then addTimer(self,'flyout',1) end -- start the countdown to make the flyout


    end
    self:addToDirtyZone() -- because the image was just changed
  end
  
  local removeFlyout = function()
    if props.flyout then props.flyout:purge() end
    props.flyout=nil
    doArrange = true
  end
  
  props.onDragAway = function(self)
    if Timers and Timers.flyout then removeTimer(self,'flyout') end
    if props.flyout then addTimer(self, 'removeFlyout', 1) end
  end
  
  props.onTimerComplete = {}
  props.onTimerComplete.flyout = function()
    local scrollY = 0
    if props.scrollParentY then scrollY = props.scrollParentY.scrollY end -- match the drag loop: scrolling-block sockets are offset by their scrollParentY.scrollY
    local x, y, w, h = props.arrX or props.x or 0, (props.arrY or props.y or 0) + scrollY, props.arrW or props.w or 0, props.arrH or props.h or 0
    if gfx.mouse_x > x and gfx.mouse_x < x+w and gfx.mouse_y > y and gfx.mouse_y < y+h then -- allow the flyout timer to do its complete only if the mouse is still over it.
      props.flyout = El:rect{parent=props, x=-4, y=-16, w=24, h=52, col={0,255,180,0}, ignoreParentClippedHidden=true, interactive=false} -- create the chan34 flyout socket
      props.flyout.socketMidi = El:socket{parent=props.flyout, x=0, y=0, ignoreParentClippedHidden=true, track=props.track, midi=true, mirrorImages=props.mirrorImages}
      props.flyout.socket34 = El:socket{parent=props.flyout, x=0, y=32, ignoreParentClippedHidden=true, track=props.track, chan34=true, mirrorImages=props.mirrorImages}
      doArrange = true
    end
  end
  
  props.onTimerComplete.removeFlyout = function()
    removeTimer(self, 'removeFlyout')
    removeFlyout()
  end
  
  local function sendToChan34(srcTrack, sendIdx, destTrack) -- Increase target track channel count to 4 if only 2 and 3/4 destination is chosen
    if reaper.GetMediaTrackInfo_Value(destTrack, 'I_NCHAN') < 4 then reaper.SetMediaTrackInfo_Value(destTrack, 'I_NCHAN', 4) end
    reaper.SetTrackSendInfo_Value(srcTrack, 0, sendIdx, 'I_DSTCHAN', 2)
  end

  props.onDragRelease = function(self)
    popularSends=nil
    if linksPanel then linksPanel:setOffStage(true) end
    removeTimer(self,'flyout')
    if props.flyout then removeFlyout() end
    sendWasDeleted = nil -- don't go making additional sends if the primary interaction was to delete a track, that's yukky
    
    reaper.Undo_BeginBlock()
    if dropTargetDelete~=nil then
      if dropTargetDelete=='master' then -- 'delete' a master/parent send by disabling it
        --msg('Disable Master/Parent send')
        reaper.SetMediaTrackInfo_Value(dropSource.track, 'B_MAINSEND', 0)
        reaper.Undo_EndBlock('Disable Master/Parent send',1)
      else -- delete a real send
        reaper.RemoveTrackSend(dropSource.track, 0, dropTargetDelete)
        reaper.Undo_EndBlock('Remove track send',1)
      end
      sendWasDeleted = true 
      
    else
      if self.enableMaster==true then
        reaper.SetMediaTrackInfo_Value(dropSource.track, 'B_MAINSEND', 1)
        msr.showMaster = 1 -- assuming that enabling master means you want to see master
        self.enableMaster = nil
      else
        local prevSndCnt = reaper.GetTrackNumSends(dropSource.track, 0)
        reaper.CreateTrackSend(dropSource.track, dropTarget.track)
        if self.chan34==true then sendToChan34(dropSource.track, prevSndCnt, dropTarget.track) end-- make that send you just made be to channels 3/4
        if self.midi==true then 
          reaper.SetTrackSendInfo_Value(dropSource.track, 0, prevSndCnt, 'I_SRCCHAN', -1) -- -1 for no audio send
          reaper.SetTrackSendInfo_Value(dropSource.track, 0, prevSndCnt, 'I_MIDIFLAGS', 0) -- because the Reaper pref 'Sends send MIDI by default' might be off
        end
        reaper.Undo_EndBlock('Add track send',1)
        addToRecentSendTargets(dropTarget.track)
        msr.showSend = 1 -- assuming that creating a new send means you want to see sends
      end
    end

    if #additionalSourceTracks>0 and sendWasDeleted~=true then -- additional tracks have a simplified 'if there isn't a send, add one, but ask first' functionality

      local potentialNewSends = {}
      for i, additionalSourceTrack in ipairs(additionalSourceTracks) do
        local existingSendsCount = reaper.GetTrackNumSends(additionalSourceTrack, 0)-- Check if there's already a send from this additionalSourceTrack to dropTarget.track
        local alreadyHasSend = false
        for j = 0, existingSendsCount - 1 do
          if reaper.GetTrackSendInfo_Value(additionalSourceTrack, 0, j, 'P_DESTTRACK') == dropTarget.track then
            alreadyHasSend = true break end
        end
        if not alreadyHasSend and additionalSourceTrack ~= dropTarget.track then -- there is no existing send, add to potentialNewSends with a note of its track name
          local _, trackName = reaper.GetTrackName(additionalSourceTrack)
          table.insert(potentialNewSends, {track = additionalSourceTrack, name = trackName})
        end
      end
      
      if #potentialNewSends > 0 then -- These would be one or more additional new send sources to this target, ask the user
        local trackNames = {}
        for i, sendInfo in ipairs(potentialNewSends) do table.insert(trackNames, sendInfo.name) end
        local trackNamesString = table.concat(trackNames, '\n')
        local _, targetTrack = reaper.GetTrackName(dropTarget.track)
        local toChan34str = ''
        if self.chan34==true then toChan34str = ' channel 3/4' end
        
        local retval=reaper.ShowMessageBox('Also add sends to '..targetTrack..toChan34str..' from:\n\n'..trackNamesString, 'Multiple tracks are selected', 4)
        if retval == 6 then  -- 6 = Yes
          reaper.Undo_BeginBlock()
          for i, sendInfo in ipairs(potentialNewSends) do
            local prevSndCnt = reaper.GetTrackNumSends(sendInfo.track, 0)
            reaper.CreateTrackSend(sendInfo.track, dropTarget.track) 
            if self.chan34==true then sendToChan34(sendInfo.track, prevSndCnt, dropTarget.track) end-- make that send you just made be to channels 3/4
            if self.midi==true then 
              reaper.SetTrackSendInfo_Value(sendInfo.track, 0, prevSndCnt, 'I_SRCCHAN', -1) -- -1 for no audio send
              reaper.SetTrackSendInfo_Value(sendInfo.track, 0, prevSndCnt, 'I_MIDIFLAGS', 0) -- because the Reaper pref 'Sends send MIDI by default' might be off
            end
          end
          reaper.SetOnlyTrackSelected(dropTarget.track)-- select the receiving track, to feedback that a number of receives have been added
          reaper.Undo_EndBlock('Add track send to additional selected tracks', 1)
        end
      end
      
    end
    additionalSourceTracks = nil -- finished with that
    doPopulate = true
    gfx.setcursor(curArrow) -- restore the default cursor when the cable drop completes
  end
  
  props.onDragAbandon = function(self)

    popularSends=nil
    if linksPanel then linksPanel:setOffStage(true) end 
    removeTimer(self,'flyout')
    if props.flyout then removeFlyout() end
    gfx.setcursor(curArrow) -- restore the default cursor when the cable drag ends
  end

  
  return self:button(props)
end


function El:linkSlot(props)
  
  local trackCol, textCol = {129,137,137}, {180,180,180}
  local trackCustomCol = getTrackCustomColor(props.track)
  if trackCustomCol then
    trackCol, textCol = trackCustomCol, trackCustomCol
  end
  local _, trackName = reaper.GetTrackName(props.track)
  props.text={style=3, align=6, str=trackName, col=textCol}
  local minLength = 40 
  local titleLength = math.max(props.longestTrackName + 14, minLength) 

  local container = El:rect{parent=props.parent, x=props.x, y=props.y, w=props.w, h=props.h, r={toEdge, props.parent, 'right', 1}, interactive=false}
  container.anchor = El:rect{parent=container, drawBlock=drawBlockIndex.overlayImg, x=0, y=0, w=props.w, h=props.h, r={toEdge, container, 'right', 1}, col={0,0,0,0}, interactive=false} 
  El:rect{parent=container.anchor, drawBlock=drawBlockIndex.overlayImg, x=-34-titleLength, y=0, w=titleLength+26, h=props.h, l={toEdge, container.anchor, 'right', 1}, col={50,100,250,0}, img='link_bg', 
    interactive=false} -- NB on the directDraw overlayImg block
  El:rect{parent=container.anchor, drawBlock=drawBlockIndex.overlayContent, x=-32-titleLength, y=3, w=titleLength+16, h=26, l={toEdge, container.anchor, 'right', 1}, col={0,0,255,0}, 
   img='link_bg_underfill', interactive=false} -- underfill
  container.title = El:rect{parent=container.anchor, drawBlock=drawBlockIndex.overlayContent, x=(titleLength*-1) -28, y=4, w=titleLength, h=props.h-8, l={toEdge, container.anchor, 'right', 1}, 
    text=props.text, interactive=false}
  El:rect{parent=container.anchor, drawBlock=drawBlockIndex.overlayContent, x=-32-titleLength, y=3, w=titleLength+16, h=26, l={toEdge, container.anchor, 'right', 1}, col={0,0,255,0}, 
    maskedCol=trackCol, img='link_bg_mask', interactive=false} -- col mask
  container.socket = El:socket{parent=container.anchor, drawBlock=drawBlockIndex.overlayImg, x=-20, y=6, l={toEdge, container.anchor, 'right', 1}, track=props.track, mirrorImages=true, inLinksPanel=true} -- NB on the directDraw overlayImg block

  return container
end

function El:fitLabel() -- if it fits, set the string
  local _, trackName = reaper.GetTrackName(self.trackProps.track)
  gfx.setfont(self.label.text.style)
  local length = (gfx.measurestr(trackName)+24)*scaleMult -- +24 is space for the container handle
  local str
  if self.arrH and length<self.arrH then str = trackName
  else str = ''
  end
  if str ~= self.label.text.str then self.label.text.str = str; self.label:addToDirtyZone() end
end

function El:graphicalFolder(props)

  local function findLastLeaf(t, skipZeroOrPinned) -- recursively find the very last track of this folder track's structure, skipZeroOrPinned excludes children with no height (probably collapsed) or pinned
    if t.children then
      for i = #t.children, 1, -1 do -- search backwards for the last valid child
        local child = t.children[i]
        if not skipZeroOrPinned then return findLastLeaf(child, skipZeroOrPinned) end
        local leaf = findLastLeaf(child, skipZeroOrPinned)
        if leaf.strip and (leaf.strip.cachedTcpH or 0) > 0 and leaf.strip.contentY ~= nil then return leaf end
      end
    end
    return t -- no valid children found, so the last leaf is me
  end

  local function removeTrackFolderState(folderTrackProps, childIdx) -- folderTrackProps is passed fresh from currentTrackProps, not captured from stale props
    local childLastLeaf = findLastLeaf(folderTrackProps.children[childIdx]) -- this will become the new last leaf, after its been un-foldered
    local prevLeaf = childIdx > 1 and findLastLeaf(folderTrackProps.children[childIdx-1]) or folderTrackProps
    local childLeafDepth = getDeferredFolderDepth(childLastLeaf.track)
    setDeferredFolderDepth(childLastLeaf.track, childLeafDepth + 1) -- this is the new end
    local prevDepth = getDeferredFolderDepth(prevLeaf.track)
    setDeferredFolderDepth(prevLeaf.track, prevDepth - 1) -- you are no longer the end
  end

  local function addTrackFolderState(trackProps, newLastTrackProps) -- make the second entry the (perhaps new) last track of a folder in the first entry
    local newLastLeaf = findLastLeaf(newLastTrackProps) 
    if trackProps.children then -- the track is already a folder, find its last leaf and fix its I_FOLDERDEPTH
      local oldLastLeaf = findLastLeaf(trackProps)
      setDeferredFolderDepth(oldLastLeaf.track, trackProps.fDepth + 1 - oldLastLeaf.fDepth)
    else setDeferredFolderDepth(trackProps.track, 1) -- else this will be a new folder, fix the I_FOLDERDEPTH of the track itself
    end 
    local closingDepth = (newLastLeaf.fDepth + newLastLeaf.I_FOLDERDEPTH) - (trackProps.fDepth + 1)
    if newLastTrackProps.children then -- the new end is itself a folder, find its last leaf and fix its I_FOLDERDEPTH
      setDeferredFolderDepth(newLastLeaf.track, closingDepth + (newLastTrackProps.fDepth - newLastLeaf.fDepth))
    else setDeferredFolderDepth(newLastTrackProps.track, closingDepth) -- else new end is just a track, fix its I_FOLDERDEPTH to close
    end 
  end 

  local mainCol, contrastCol, labelCol, bottomEdgeCol, borderCol = {0,0,0,0}, {0,0,0,0}, {0,0,0,0}, {0,0,0,0}, {0,0,0,0}
  local calculateCols = function()
    mainCol = getTrackCustomColor(props.trackProps.track)
    if not mainCol then -- no custom color
      if (tcpBgCol~=nil and foldersPrefs.fpUseThemeBgCol==1) then mainCol = tcpBgCol -- is Default_7.0 and preference is on; use that
      else mainCol = foldersPrefs.fpBgCol -- use the preference color
      end
    end
    local lum = luminanceFromRGB(mainCol[1]/255, mainCol[2]/255, mainCol[3]/255)

    if lum>0.5 then contrastCol = {51,51,51,180} -- the 'drag past here' topMark, and the folder expand/contract handle 
    else contrastCol = {255,255,255,180} end -- light on dark bg
    
    if lum>0.5 then labelCol = {51,51,51,255} -- label text, dark on light bgs
    elseif lum>0.3 then labelCol = {255,255,255,255} -- very light on slightly dark bg
    else labelCol = {255,255,255,200} end -- light on very dark bg

    if lum>0.3 then borderCol = {51,51,51,180} -- colour of the bitmap masked border, dark on light bgs
    else borderCol = {255,255,255,80} end -- light on dark bg

    if lum>0.3 then bottomEdgeCol = mainCol -- the bottom edge rect, just the normal body fill colour on light bgs
    else bottomEdgeCol = {255,255,255,100} -- light on dark bg
    end

    return mainCol, contrastCol, labelCol, bottomEdgeCol, borderCol
  end
  calculateCols() -- set these in advance to prevent flashing when container is remade in populate

  local cFolderIndent = 20
  local initScaledH = nil -- an accurate starting height might exist in the drag cache if there's a drag currently happening
  if dragCache.pendingHeightRestore and dragCache.pendingHeightRestore.track == props.trackProps.track then initScaledH = props.trackProps.scaledH end
  
  local container = El:rect{parent=props.parent, x=props.trackProps.fDepth*cFolderIndent, w=0, scaledH = initScaledH, r={toEdge, canvas, 'right', 1}, col= {200,80,80, 0}, interactive=false, 

    ignoreParentClippedHidden=true, trackProps=props.trackProps,
    onArrange = function(self)
      
      if props.trackProps.strip and props.trackProps.strip.arrY ~= nil then
        self.rawTrackY = props.trackProps.strip.rawTrackY  -- the strip's rawTrackY is where Reaper is currently drawing that track.
        if self.drawBlock==drawBlockIndex.pinned then self.arrY = props.trackProps.strip.screenY or props.trackProps.strip.rawTrackY -- on a pinned block
        else self.arrY = props.trackProps.strip.arrY end -- on a scrolling block
        
        local isDragging = dragCache.pendingHeightRestore and dragCache.pendingHeightRestore.track==props.trackProps.track
        if not isDragging then -- only recompute height when not mid-drag (drag sets scaledH directly)
          if props.trackProps.B_TCPPIN > 0 and reaper.GetToggleCommandStateEx(0, 43573) == 0 then self.arrH = props.trackProps.strip.arrH; self.scaledH = self.arrH -- pinned track: just be your strip's H
          else -- not pinned, so might be a folder structure, h will need to be to the bottom of the last leaf of the structure.
            if not self.lastLeaf then self.lastLeaf = findLastLeaf(props.trackProps, true) end -- cache that for later onArrange efficiency. True means exclude zeroHeight (collapsed) and pinned tracks
            if self.lastLeaf.strip and self.lastLeaf.strip.arrY ~= nil then 
              self.arrH = self.lastLeaf.strip.rawTrackY + self.lastLeaf.strip.arrH - props.trackProps.strip.rawTrackY; self.scaledH = self.arrH-- bottom of lastLeaf minus top of this track
             end
          end
        end

        if self.doFitLabel or self.heightsChangedCount ~= self.parent.heightsChangedCount then -- asked to refit, or heights have changed in my block
          self.doFitLabel, self.heightsChangedCount = nil, self.parent.heightsChangedCount
          self:fitLabel()
        end
      end
    end,
    onReaperChange = function(self)
      if not (props.trackProps.strip and props.trackProps.strip.arrY ~= nil) then return end -- not yet arranged; nothing to draw into the buffer yet
      self.lastLeaf = nil
      self.mainCol, self.contrastCol, self.labelCol, self.bottomEdgeCol, self.borderCol = calculateCols()
      
      if self.mainColOld==nil or RGBNotSame(self.mainCol, self.mainColOld)==true then -- color has changed. 
        if self.colFill and self.border then -- update the child elements
          self.colFill.maskedCol, self.border.maskedCol, self.bottomEdge.col, self.label.text.col = self.mainCol, self.borderCol, self.bottomEdgeCol, self.labelCol
          self.colFill:addToDirtyZone(); self.border:addToDirtyZone() -- redraw all that
          if self.bottomEdge then self.bottomEdge:addToDirtyZone() end
          self.label:addToDirtyZone()
        end
        self.mainColOld = self.mainCol -- update that
      end 
      
      if props.trackProps.folderParent then
        local parentCompact = reaper.GetMediaTrackInfo_Value(props.trackProps.folderParent.track, 'I_FOLDERCOMPACT')
        if not dragCache.heightBar and (self.parentCompactOld == nil or parentCompact ~= self.parentCompactOld) then
          self.parentCompactOld = parentCompact -- folder collapsed state (only valid on folders), 0=normal, 1=collapsed, 2=fully collapsed
          self.border:setOffStage(parentCompact > 1)
          self.heightBar:setOffStage(parentCompact > 1)
          self.handle:setOffStage(parentCompact > 1)
        end
      else if not dragCache.heightBar then self.handle:setOffStage(false) end -- handle is created offStage so it doesn't flash during resize based populate activities
      end
      
      if props.trackProps.B_TCPPIN>0 or props.trackProps.isMaster then self.handle:setOffStage(true) end -- don't even try manipulating folder structure on pinned tracks, terrifying
      if foldersPrefs.fpShowTrackLabel==1 then self.label.offStage = (topMarksActiveTrack == props.trackProps.track) or nil end -- restore label offStage after a populate during drag
      self.doFitLabel = true

    end
    }

  container.doResizeChildTracks = function(dY)
    if dY > 0 and reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'I_FOLDERCOMPACT') > 0 then
      reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'I_FOLDERCOMPACT', 0) -- remove folder collapsed state so children can expand
    end
    if container.trackProps.children and #container.trackProps.children > 0 then
      if not dragCache.heightBar then -- new drag, store initial heights
        dragCache.heightBar = {track=container.trackProps.track, initChildHeights={}}
        for i, childProps in ipairs(container.trackProps.children) do dragCache.heightBar.initChildHeights[i] = reaper.GetMediaTrackInfo_Value(childProps.track, 'I_TCPH') end
      end
      local unlockedChildren = 0
      for i, childProps in ipairs(container.trackProps.children) do
        if reaper.GetMediaTrackInfo_Value(childProps.track, 'B_HEIGHTLOCK') == 0 then unlockedChildren = unlockedChildren + 1 end
      end
      if unlockedChildren>0 then
        local dHperChild = dY*scaleMult/unlockedChildren
        for i, childProps in ipairs(container.trackProps.children) do
          if reaper.GetMediaTrackInfo_Value(childProps.track, 'B_HEIGHTLOCK') == 0 and dragCache.heightBar.initChildHeights[i] then
            local newH = math.max(1, math.floor(dragCache.heightBar.initChildHeights[i] + dHperChild))
            reaper.SetMediaTrackInfo_Value(childProps.track, 'I_HEIGHTOVERRIDE', newH)
          end
        end
      end
      reaper.TrackList_AdjustWindows(false) -- because of the reason
    end
  end
  
  container.colFill = El:rect{parent=container, x=0, y=0, w=0, h=0, r={toEdge, container, 'right', 1}, b={toEdge, container, 'bottom', 1}, maskedCol=mainCol,
    img='folder_track_bg_colMask', interactive=false}
  
  container.border = El:rect{parent=container, x=0, y=0, w=0, h=0, r={toEdge, container, 'right', 1}, b={toEdge, container, 'bottom', 1}, interactive=false,
    maskedCol=borderCol, img='folder_track_border' }

  container.label = El:rect{parent=container, x=0, y=6, w=cFolderIndent, h=-20, col= {255,0,0,0}, b={toEdge, container, 'bottom', 1}, interactive=false, offStage=true,
    text={style=3, align=5, str='', col=labelCol, padding=0, vertical=true}
    }
  
  container.buttonBox = El:rect{parent=container, x=20, y=props.trackProps.yPadding/scaleMult, w=0, h=0, r={toEdge, container, 'right', 1}, 
        col={255,0,0,0}, interactive=false, ignoreParentClippedHidden=true,
        onArrange = function(self) self.arrH = (props.trackProps.strip.cachedTcpH or props.trackProps.strip.arrH or 0) - 2; self.scaledH = self.arrH end -- cachedTcpH is where the track H is stored without env lane heights
        }
    
  if foldersPrefs.fpShowPinButton ~= 0 then
    container.buttonPinned = El:toggleValueButton{parent=container.buttonBox, w=22, h=22, img='button_trackPin', toolTip='Set track to Pinned',
      getValue = function(self) return container.trackProps.B_TCPPIN end,
      onToggle = function(self, currentValue)
        reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'B_TCPPIN', 1-currentValue)
        reaper.TrackList_AdjustWindows(false)
        doPopulate = true
      end
    }
  end
          
  if foldersPrefs.fpShowHideButton ~= 0 and not props.trackProps.isMaster then
    container.buttonHidden = El:toggleValueButton{parent=container.buttonBox, flow=true, w=22, h=22, img='button_trackHide', toolTip='Set track to Hidden',
      getValue = function(self) return 1-reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'B_SHOWINTCP') end,
      onToggle = function(self, currentValue)
        reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'B_SHOWINTCP', currentValue)
        reaper.TrackList_AdjustWindows(false)
        doPopulate = true
      end
    }
  end
  
  dropStyle_freeze = {h=30, text={style=3}, margin=8, col={50,90,50,0}, img='none', odd = dropStyle_1.odd, even = dropStyle_1.even, sel = dropStyle_1.sel }
  if foldersPrefs.fpShowFreezeButton ~= 0 and not props.trackProps.isMaster then
    container.buttonFreeze = El:toggleValueButton{parent=container.buttonBox, flow=true, x=0, w=22, h=22, img='button_freeze', toolTip='Freeze track',
      getValue = function(self) return reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'I_FREEZECOUNT') end,
      onToggle = function(self, currentValue)
      
        local currentSelection = {} 
        for i = 0, reaper.CountTracks(0) - 1 do 
          local t = reaper.GetTrack(0, i)
          if reaper.IsTrackSelected(t) then table.insert(currentSelection, t) end -- save track selection
        end
        reaper.SetOnlyTrackSelected(container.trackProps.track) -- select just this track
        if currentValue>0 then -- unfreeze
          if container.freezeDrop then container.freezeDrop.offStage = true end
          reaper.Main_OnCommandEx(41644,0,0) 
          reaper.SetTrackSelected(container.trackProps.track, false) -- deselect this track
          for i, track in ipairs(currentSelection) do reaper.SetTrackSelected(track, true) end -- restore saved track selection 
        else -- spawn dropDown and freeze
          if container.freezeDrop then container.freezeDrop.offStage = false end
          self.currentSelection = currentSelection -- store to self so that freezeDrop.onChange can use it at self.parent.currentSelection
          container.freezeDrop:onMouseDown() 
        end

      end
    }
    container.freezeDrop = El:dropDown{parent=container.buttonFreeze, x=0, y=16, w=0, h=0,img='none', dropStyle = dropStyle_freeze, readout=false, offStage=true, 
          options={'Mono', 'Stereo', 'Multichannel'}, interactive=false,
          onChange=function(index, value, self) 
            if index == 1 then reaper.Main_OnCommandEx(40901, 0, 0)
            elseif index == 2 then reaper.Main_OnCommandEx(41223, 0, 0)
            elseif index == 3 then reaper.Main_OnCommandEx(40877, 0, 0)
            end 
            reaper.SetTrackSelected(container.trackProps.track, false) -- deselect this track
            for i, track in ipairs(self.parent.currentSelection) do reaper.SetTrackSelected(track, true) end -- restore saved track selection
            self.parent.currentSelection = nil
          end
        }
  end
      
  if foldersPrefs.fpShowSpacerButton ~= 0 and not props.trackProps.isMaster then
    container.buttonSpacer = El:toggleValueButton{parent=container.buttonBox, flow=true, w=22, h=22, img='button_spacer', toolTip='Track spacer above',
      getValue = function(self) return reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'I_SPACER') end,
      onToggle = function(self, currentValue)
        reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'I_SPACER', 1-currentValue)
        reaper.TrackList_AdjustWindows(false)
        doPopulate = true
      end
    }
  end

  if foldersPrefs.fpShowFLButton ~= 0 and not props.trackProps.isMaster then
    container.buttonLanes = El:toggleValueButton{parent=container.buttonBox, flow=true, w=22, h=22, img='button_lanes', toolTip='Fixed item lanes',
      getValue = function(self) return reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'I_FREEMODE') end,
      onToggle = function(self, currentValue)
        if currentValue>0 then reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'I_FREEMODE', 0)
        else reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'I_FREEMODE', 2)
        end
        reaper.UpdateTimeline()
      end
    }
  end
  
  if foldersPrefs.fpShowLockHeightButton ~= 0 then
    container.buttonLockHeight = El:toggleValueButton{parent=container.buttonBox, flow=true, w=22, h=22, img='button_lockHeight', toolTip='Lock height',
      getValue = function(self) return reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'B_HEIGHTLOCK') end,
      onToggle = function(self, currentValue)
        if currentValue>0 then reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'B_HEIGHTLOCK', 0)
        else
          local h = reaper.GetMediaTrackInfo_Value(container.trackProps.track, 'I_TCPH')
          reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'I_HEIGHTOVERRIDE', h)
          reaper.SetMediaTrackInfo_Value(container.trackProps.track, 'B_HEIGHTLOCK', 1)
          reaper.TrackList_AdjustWindows(false)
        end
      end
    }
  end
  
  
  local lineBreak = El:rect{parent=container.buttonBox, flow=true, w=10000, h=0, interactive=false}
  local envCount = (props.trackProps.strip.cachedEnvData and props.trackProps.strip.cachedEnvData.count) or reaper.CountTrackEnvelopes(props.trackProps.track)
  for envIdx = 0, envCount - 1 do
    local env = reaper.GetTrackEnvelope(props.trackProps.track, envIdx)
    local thisEnvHeight = reaper.GetEnvelopeInfo_Value(env, "I_TCPH") * pixelScale / scaleMult
    local envYtoParentTrack = reaper.GetEnvelopeInfo_Value(env, "I_TCPY") * pixelScale / scaleMult
    local _, name = reaper.GetEnvelopeName(env)
    local _, SHOWLANE = reaper.GetSetEnvelopeInfo_String(env, 'SHOWLANE', '', false)
    local P_DESTTRACK = reaper.GetEnvelopeInfo_Value(env, "P_DESTTRACK")
    
    local trackName = ''
    if P_DESTTRACK~=0 then _, trackName = reaper.GetTrackName(P_DESTTRACK) end
    
    local function getEnvStr(e, str) -- get an envelope string property; returns the value string or nil if the envelope pointer is invalid
      if not reaper.ValidatePtr(e, 'TrackEnvelope*') then return nil end
      local _, val = reaper.GetSetEnvelopeInfo_String(e, str, '', false)
      return val
    end
    
    local function getEnvCol(e)
      local c = folderEnvDefCol
      local ACTIVE = getEnvStr(e, 'ACTIVE')
      if ACTIVE=='0' then c = {100,100,100}
      elseif P_DESTTRACK~=0 and folderColSendEnvs==1 then  c = getTrackCustomColor(P_DESTTRACK) or c
      elseif folderColEnvs==1 then
        local I_DISPLAYEDCOLOR = reaper.GetEnvelopeInfo_Value(env, "I_DISPLAYEDCOLOR")
        local r,g,b = reaper.ColorFromNative(I_DISPLAYEDCOLOR)
        c = {r,g,b}
      end
      return c
    end
    local envCol = getEnvCol(env)
    
    local function setEnvStr(str, value, undoMsg)
      reaper.Undo_BeginBlock()
      reaper.GetSetEnvelopeInfo_String(env, str, value, true)
      reaper.Undo_EndBlock(undoMsg, -1)
    end
    
    local function ctrlHideOtherEnvs() -- set the other envs on this track to be all hidden or all not hidden
      local others, anyOtherHidden = {}, false
      for otherEnvIdx = 0, ((props.trackProps.strip.cachedEnvData and props.trackProps.strip.cachedEnvData.count) or reaper.CountTrackEnvelopes(props.trackProps.track)) - 1 do
        local otherEnv = reaper.GetTrackEnvelope(props.trackProps.track, otherEnvIdx)
        if otherEnv ~= env then
          local otherVisible = getEnvStr(otherEnv, 'VISIBLE')
          anyOtherHidden = anyOtherHidden or otherVisible == '0'
          table.insert(others, otherEnv)
        end
      end
      local newState = anyOtherHidden and '1' or '0' -- if any are hidden then new VSISBLE state is 1 (show all), if not then its 2 (hide all)
      reaper.Undo_BeginBlock()
      for _, otherEnv in ipairs(others) do reaper.GetSetEnvelopeInfo_String(otherEnv, 'VISIBLE', newState, true) end
      reaper.Undo_EndBlock('Change hidden state of other envelopes', -1)
    end

    
    if not envHasOwnLane(env) then -- is in the media lane or is hidden
    
      local mediaLaneEnv = El:rect{parent=container.buttonBox, x=0, y=0, flow=true, w=40, r={toEdge, container.buttonBox, 'right', 1}, h=20, env=env, maskedCol=envCol, img='env_bg_colMask',
        interactive=false, text={style=2, align=4, str=name..': '..trackName, col={255,255,255,0}} }
      local flowStart = El:rect{parent=mediaLaneEnv, x=16, y=2, w=0, h=16, col={0,100,40,0}, interactive=false}
      
      if envsPrefs.epShowLaneButton ~= 0 then
        if SHOWLANE=='0' then
          El:button{parent=mediaLaneEnv, x=2, y=0, flow=true, w=16, h=16, img='button_envToLane_off',  toolTip='Move to envelope lane' ,
            onMouseDown = function(self)
              setEnvStr('SHOWLANE', '1', 'Move envelope to envelope lane')
              reaper.TrackList_AdjustWindows(false)
              doPopulate = true
            end
            }
        else -- else I'm not really in the media lane, I'm just here because I'm hidden
          El:button{parent=mediaLaneEnv, x=2, y=0, flow=true, w=16, h=16, img='button_envToMedia',  toolTip='Move to media lane' ,
            onMouseDown = function(self)
              setEnvStr('SHOWLANE', '0', 'Move envelope to media lane')
              reaper.TrackList_AdjustWindows(false)
              doPopulate = true
            end
            }
        end
      end
      
      if envsPrefs.epShowHideButton ~= 0 then
        El:toggleValueButton{parent=mediaLaneEnv, x=2, flow=true, w=16, h=16,  img='button_envHide', toolTip='Hide envelope',
          getValue = function(self) 
            local visible = getEnvStr(env, 'VISIBLE')
            return (visible == '0') and 1 or 0 -- logic is backwards (hidden button, visible parameter)
          end,
          onToggle = function(self, currentValue, mods)
            if mods and mods.ctrl and currentValue == 0 then ctrlHideOtherEnvs() -- ctrl only matters if this env is not hidden
            else setEnvStr('VISIBLE', tostring(currentValue), 'Toggle hide envelope') -- normal: toggle this env
            end
            reaper.TrackList_AdjustWindows(false)
            doPopulate = true
          end
        }
      end
        
      El:toggleValueButton{parent=mediaLaneEnv, x=2, flow=true, w=16, h=16, img='button_envActive', toolTip='Bypass',
          getValue = function(self) 
            local active = getEnvStr(env, 'ACTIVE')
            return (active == '0') and 1 or 0 -- logic is backwards (bypass button, active parameter)
          end,
          onToggle = function(self, currentValue)
            setEnvStr('ACTIVE', tostring(currentValue), 'Toggle envelope bypass') -- send the current value because sending true (its bypasses) as the new state for 'ACTIVE'
            reaper.TrackList_AdjustWindows(false)
            doPopulate = true
          end
        }
      local envLabelW = envsPrefs.epShowClearButton ~= 0 and -60 or -42
      mediaLaneEnv.label = El:rect{parent=mediaLaneEnv, x=2, flow=true, w=envLabelW, h=16, minW=0, r={toEdge, mediaLaneEnv, 'right', 1}, interactive=false, col={44,44,44,255},
        text={style=2, align=4,  str=name..' '..trackName, col={255,255,255,210}} }
      if envsPrefs.epShowClearButton ~= 0 then
        El:button{parent=mediaLaneEnv, x=2, y=0, flow=true, w=16, h=16, img='button_envClear_off',  toolTip='Clear envelope' ,
          onMouseDown = function(self)
            local prevEnv = reaper.GetSelectedEnvelope(0) -- save the selected env
            reaper.Undo_BeginBlock()
            reaper.SetCursorContext(2, env) -- select this env
            reaper.Main_OnCommand(40065, 0) -- Envelope: Clear or remove envelope
            if prevEnv and reaper.ValidatePtr(prevEnv, 'TrackEnvelope*') then reaper.SetCursorContext(2, prevEnv) end -- restore the selected env
            reaper.Undo_EndBlock('Clear envelope: '..name, -1)
            doPopulate = true
          end
          }
      end
      
    else -- is in its own lane and visible
      local envLaneEnv = El:rect{parent=container, x=20, y=envYtoParentTrack-1, w=0, h=thisEnvHeight, r={toEdge, container, 'right', 1}, maskedCol=envCol, img='env_bg_colMask',
        interactive=false, ignoreParentClippedHidden=true, env=env,
        onArrange = function(self)
          local envData = props.trackProps.strip.cachedEnvData and props.trackProps.strip.cachedEnvData[self.env]
          if envData then
            self.arrH, self.scaledH = envData.h, envData.h
            self.arrY = (container.arrY or 0) + envData.y - pixelScale -- envData.y is I_TCPY relative to container top; -pixelScale for 1px border
          end
        end,
        onReaperChange = function(self)
          if reaper.ValidatePtr(self.env, 'TrackEnvelope*') and RGBNotSame(self.maskedCol, getEnvCol(self.env)) then doPopulate=true end -- env colour changed
        end
        }
        
      local envLaneButtonBox = El:rect{parent=envLaneEnv, x=12, r={toEdge, envLaneEnv, 'right', 1}, b={toEdge, envLaneEnv, 'bottom', 1}, innerPadding=2,
        col={255,0,0,0}, interactive=false, ignoreParentClippedHidden=true}
      local flowStart = El:rect{parent=envLaneButtonBox, x=0, y=4, w=0, h=16, col={0,100,40,200}, interactive=false}
      if envsPrefs.epShowLaneButton ~= 0 then 
        El:button{parent=envLaneButtonBox, x=0, y=0, flow=true, w=16, h=16, img='button_envToMedia', toolTip='Move to media lane',
          onMouseDown = function(self)
            setEnvStr('SHOWLANE', '0', 'Move envelope to media lane')
            reaper.TrackList_AdjustWindows(false)
            doPopulate = true
          end
          }
      end
      
      if envsPrefs.epShowHideButton ~= 0 then
        El:button{parent=envLaneButtonBox, x=0, y=0, flow=true, w=16, h=16, img='button_envHide_off', toolTip='Hide envelope',
          onMouseDown = function(self, mods)
            if mods and mods.ctrl then ctrlHideOtherEnvs() -- ctrl does show/hide on other envs instead
            else setEnvStr('VISIBLE', '0', 'Hide envelope')
            end
            reaper.TrackList_AdjustWindows(false)
            doPopulate = true
          end
          }
      end
        
      local str, strBgCol = '', {44,44,44,0}
      if envLaneEnvsName==1 then str = name..': '..trackName; strBgCol = {44,44,44,255} end
      local envLabelW = envsPrefs.epShowClearButton ~= 0 and -22 or -4
      local envLabel = El:rect{parent=envLaneButtonBox, x=0, y=0, flow=true, w=envLabelW, h=16, minW=0, r={toEdge, envLaneButtonBox, 'right', 1}, interactive=false, col=strBgCol,
        text={style=2, align=4,  str=str, col={255,255,255,210}} }
      if envsPrefs.epShowClearButton ~= 0 then
        El:button{parent=envLaneButtonBox, x=0, y=0, flow=true, w=16, h=16, img='button_envClear_off',  toolTip='Clear envelope' ,
          onMouseDown = function(self)
            local prevEnv = reaper.GetSelectedEnvelope(0) -- save the selected env
            reaper.Undo_BeginBlock()
            reaper.SetCursorContext(2, env) -- select this env
            reaper.Main_OnCommand(40065, 0) -- Envelope: Clear or remove envelope
            if prevEnv and reaper.ValidatePtr(prevEnv, 'TrackEnvelope*') then reaper.SetCursorContext(2, prevEnv) end -- restore the selected env
            reaper.Undo_EndBlock('Clear envelope: '..name, -1)
            doPopulate = true
          end
          }
      end
        
    end
    
  end
  

  container.heightBar = El:rect{parent=container, x=25, y=-6, w=20, h=6, r={toEdge, container, 'right', 1}, t={toEdge, container, 'parentBottom', 1}, 
    img='folder_track_botEdge', iType=3, mouseOverCursor=curUpDown, toolTip='Proportional resize',
    onArrange = function(self)
      if self.arrY and self.parent.arrY and self.arrY < self.parent.arrY then self.parentClippedHidden = true end
    end,
    onDrag = function(dX, dY, self)
      if props.trackProps.folderParent and props.trackProps.folderParent.container then props.trackProps.folderParent.container.doResizeChildTracks(dY) -- resize all of your parent's children
      else -- track has no parent; resize the track itself
        if reaper.GetMediaTrackInfo_Value(props.trackProps.track, 'B_HEIGHTLOCK')>0 then return end -- height is locked, do nothing
        if not dragCache.heightBar then dragCache.heightBar = {track=props.trackProps.track, initH=reaper.GetMediaTrackInfo_Value(props.trackProps.track, 'I_TCPH')} end
        local newH = math.max(1, math.floor(dragCache.heightBar.initH + dY * scaleMult))
        reaper.SetMediaTrackInfo_Value(dragCache.heightBar.track, 'I_HEIGHTOVERRIDE', newH)
        reaper.TrackList_AdjustWindows(false)
      end
    end,
    onMouseAway = function(self)
      if gfx.mouse_cap & 1 == 0 then dragCache.heightBar = nil end -- mouseed away without the mouse down, clear the cache
    end,
    mouseUp = function(self)
      if activeMouseElement==self and dragCache.heightBar then dragCache.heightBar=nil end
    end
    }
  
  local trackCount, bottomEdgeH = reaper.CountTracks(0), 0
  if props.trackProps.trackIdx==trackCount-1 then bottomEdgeH=1 end -- bottom edge of the last track
  container.bottomEdge = El:rect{parent=container, x=6, y=-1, w=0, h=bottomEdgeH, r={toEdge, container, 'right', 1}, t={toEdge, container, 'parentBottom', 1}, 
    col=bottomEdgeCol, interactive=false} -- rect needed when bottom edge is contrast colour not body colour
  
  if not props.trackProps.folderParent then -- root track, need to draw the left edge
    container.leftEdge = El:rect{parent=container, x=0, y=6, w=1, h=-6, b={toEdge, container, 'bottom', 1}, col=borderCol, interactive=false}
  end
  
  props.trackProps.container = container -- store a pointer to my graphicalFolder element so my children can use folderParent.container
  if props.trackProps.children then
    for j,k in ipairs(props.trackProps.children) do
      k.topMark = El:rect{parent=container, x=8, y=(k.rawTrackY-props.trackProps.rawTrackY)/scaleMult, w=10, h=1, col=contrastCol, offStage=(topMarksActiveTrack ~= props.trackProps.track)} -- child top marks
    end
  end
  
  local function findInStack(stack, targetTrack) -- fetch trackProps each time, because folderStack might have changed
    for _, tp in ipairs(stack) do
      if tp.track == targetTrack then return tp end
      if tp.children then local found = findInStack(tp.children, targetTrack); if found then return found end end
    end
  end

  local function findCurrentContainer() -- populate rebuilds the stack so handle's parent container no longer exists. Find which container now points to the handle's track
    for _,drawBlock in pairs(els) do
      for i, el in ipairs(drawBlock) do
        if el.trackProps and el.trackProps.track == props.trackProps.track and el.parent == trackContainer then return el end
      end
    end
  end
  
  container.handle = El:rect{parent=container, x=0, y=-20, w=20, h=20, t={toEdge, container, 'parentBottom', 1}, maskedCol=contrastCol, props=props, img='node_down', iType=3, 
    offStage = true, mouseOverCursor=curUpDown,
    onArrange = function(self)
      if self.arrY and self.parent.arrY and self.arrY < self.parent.arrY then self.parentClippedHidden = true end
    end,
    onReaperChange = function(self) -- gets done on init, also gets done when jiggerypokery has occured with the folderStack
      self.maskedCol = contrastCol
      local currentTrackProps = findInStack(trackContainer.folderStack, props.trackProps.track) or props.trackProps
      if currentTrackProps.I_FOLDERDEPTH==1 then -- its a folder
        local lastLeaf = findLastLeaf(currentTrackProps)
        local lastProjectTrackIsChild = (lastLeaf.trackIdx == reaper.CountTracks(0)-1) -- its last leaf is the last track in the project
        self.img, self.imgIdx = lastProjectTrackIsChild and 'node_up' or 'node_up_down', nil
      else
        if currentTrackProps.trackIdx == reaper.CountTracks(0)-1 then self.img, self.imgIdx = nil, nil end -- track is the last track in the project and is not a folder, no handle at all.
      end
    end,
    onDrag = function(dX, dY, self)
      if not dragWagon then return end
      if dragWagon.dYoffset == nil then -- first call: initialise dragWagon as the drag agent
        dragWagon.dYoffset = dY
        dragWagon.handleEl = container.handle
        dragCache.pendingHeightRestore = nil

        dragWagon.onDrag = function(dX, dY, self) -- container.handle's onDrag will now rewrite the onDrag of the dragWagon. So note that 'Self' from here is the dragWagon.
          local currentTrackProps = findInStack(trackContainer.folderStack, props.trackProps.track) or props.trackProps
          local currentContainer = findCurrentContainer()
          if currentContainer then  currentContainer.scaledH = math.max(currentTrackProps.scaledH + (dY-self.dYoffset)*scaleMult, currentTrackProps.tcp_h) end -- math max so the container never gets smaller than the track itself
          if not dragCache.pendingHeightRestore then dragCache.pendingHeightRestore = {track = props.trackProps.track, h = currentTrackProps.scaledH} end -- keep isDragging live throughout

          if not topMarksActiveTrack and currentTrackProps.children and #currentTrackProps.children > 0 then
            topMarksActiveTrack = props.trackProps.track
            for j, k in ipairs(currentTrackProps.children) do
              if k.topMark then k.topMark.offStage = false end
            end
            local cc = findCurrentContainer()
            if cc and cc.label then cc.label.offStage = true end
            doArrange = true
          end

          if dY < self.dYoffset then -- dragging up

            if self.indentedContainers then -- clear any indent preview left over from dragging down
              for _, j in ipairs(self.indentedContainers) do j.el.scaledX = j.origX end
              self.indentedContainers, self.indentedFolderContainer = nil, nil
              doArrange = true
            end

            if currentTrackProps.children and #currentTrackProps.children > 0 then
              for j = #currentTrackProps.children, 1, -1 do -- go backwards by trackIdx to find the first eligible child to remove
                if currentTrackProps.children[j].fDepth == currentTrackProps.fDepth + 1 then -- if this track is a direct first-level child of this folder
                  local distFromBottom = currentTrackProps.rawTrackY + currentTrackProps.scaledH - currentTrackProps.children[j].rawTrackY -- distance from this folder's bottom to this child's top
                  dragCache.pendingHeightRestore = {track = props.trackProps.track, h = currentTrackProps.scaledH} -- track + height to restore when drag released
                  doArrange = true
                  if dY < self.dYoffset - distFromBottom/scaleMult then -- drag has passed the child track's top edge
                    if deferDraggedFolderChanges ~= 1 then reaper.Undo_BeginBlock() end
                    removeTrackFolderState(currentTrackProps, j)
                    if deferDraggedFolderChanges ~= 1 then reaper.Undo_EndBlock('Remove "'..currentTrackProps.children[j].name..'" from folder "'..currentTrackProps.name..'"', -1) end
                    dragCache.pendingHeightRestore = {track = props.trackProps.track, h = currentTrackProps.scaledH - currentTrackProps.children[j].scaledH} -- updated to exclude the removed child's height
                    self.dYoffset = self.dYoffset - distFromBottom / scaleMult -- anchor to exact threshold, not overshoot dY
                    populate('folders')
                    break
                  end
                end
              end
            end

          elseif dY > self.dYoffset then -- dragging down
            local lastLeaf = findLastLeaf(currentTrackProps)
            if lastLeaf.trackIdx+1 < reaper.CountTracks(0) then

              local function findByTrackIdx(stack, idx) -- recursively search stack for given trackIdx
                for _, tp in ipairs(stack) do
                  if tp.trackIdx == idx then return tp end
                  if tp.children then local found = findByTrackIdx(tp.children, idx); if found then return found end end
                end
              end

              local candidateProps = findByTrackIdx(trackContainer.folderStack, lastLeaf.trackIdx+1) -- get the props of the next track after this folder's lastLeaf
              if candidateProps then
                local candidateContainer = nil
                local foundCandidate = false
                for _,drawBlock in pairs(els) do
                  for i, el in ipairs(drawBlock) do
                    if el.trackProps and el.trackProps.track == candidateProps.track and el.parent == trackContainer then
                      candidateContainer = el; foundCandidate = true; break
                    end
                  end
                  if foundCandidate then break end
                end
                dragCache.pendingHeightRestore = {track = props.trackProps.track, h = currentTrackProps.scaledH}
                doArrange = true
                if candidateContainer ~= self.indentedFolderContainer then -- candidate has changed, swap the indent preview
                  if self.indentedContainers then -- restore all the old indents
                    for _, j in ipairs(self.indentedContainers) do j.el.scaledX = j.origX end
                  end
                  self.indentedFolderContainer = candidateContainer
                  if candidateContainer and candidateProps then
                    local indentLevels = math.max(0, (currentTrackProps.fDepth + 1) - candidateProps.fDepth) -- levels deeper the candidate would go (clamped >=0 to avoid shifting left)
                    local function listChildContainers(trackProps, list) -- recursively fill candidateProps with a list of the child structure containers, since they will also need indenting
                      if trackProps.container then table.insert(list, {el=trackProps.container, origX=trackProps.container.scaledX}) end
                      if trackProps.children then for _, childProps in ipairs(trackProps.children) do listChildContainers(childProps, list) end end
                    end
                    self.indentedContainers = {}
                    listChildContainers(candidateProps, self.indentedContainers)
                    for _, entry in ipairs(self.indentedContainers) do entry.el.scaledX = (entry.el.scaledX or 0) + indentLevels*20*scaleMult end
                  else self.indentedContainers = nil
                  end
                end
                if dY > self.dYoffset + ((candidateProps.rawTrackY+candidateProps.scaledH) - (currentTrackProps.rawTrackY+currentTrackProps.scaledH)) / scaleMult then
                  if deferDraggedFolderChanges ~= 1 then reaper.Undo_BeginBlock() end
                  addTrackFolderState(currentTrackProps, candidateProps)
                  if deferDraggedFolderChanges ~= 1 then reaper.Undo_EndBlock('Add "'..candidateProps.name..'" to folder "'..currentTrackProps.name..'"', -1) end
                  dragCache.pendingHeightRestore = {track = props.trackProps.track, h = currentTrackProps.scaledH + candidateProps.scaledH} -- updated to include the newly-added child's height
                  self.dYoffset = self.dYoffset + ((candidateProps.rawTrackY + candidateProps.scaledH) - (currentTrackProps.rawTrackY + currentTrackProps.scaledH)) / scaleMult -- anchor to exact threshold, not overshoot dY
                  populate('folders')
                end
              end
            end
          end
        end -- end dragWagon.onDrag

        dragWagon.mouseAway = function(self)
          gfx.setcursor(curArrow)
          if self.handleEl then self.handleEl.iFrame = 0 end
          if topMarksActiveTrack then
            local cc = findCurrentContainer()
            if cc and cc.trackProps and cc.trackProps.children then
              for _, childProps in ipairs(cc.trackProps.children) do
                if childProps.topMark then childProps.topMark.offStage = true end
              end
              if cc.label and foldersPrefs.fpShowTrackLabel==1 then cc.label.offStage = false end
            end
            topMarksActiveTrack = nil; doArrange = true
          end
          if self.indentedContainers then
            for _, entry in ipairs(self.indentedContainers) do entry.el.scaledX = entry.origX end
            self.indentedContainers, self.indentedFolderContainer = nil, nil
            doArrange = true
          end
          if dragCache.deferredFolderDepths then -- the drag has ended, time to increment deferredFolderDepths and send its outcomes to Reaper
            reaper.Undo_BeginBlock()
            for track, depth in pairs(dragCache.deferredFolderDepths) do reaper.SetMediaTrackInfo_Value(track, 'I_FOLDERDEPTH', depth) end
            reaper.Undo_EndBlock('Change folder structure', -1)
            dragCache.deferredFolderDepths = nil -- clear that
          end
          self.dYoffset = nil; doReaperGet = true
        end

      end -- end first-call init
      activeMouseElement = dragWagon
      dragWagon.onDrag(dX, dY, dragWagon)
    end, -- end of onDrag
    
    mouseAway = function(self)
      gfx.setcursor(curArrow)
      if self.img and self.iType==3 and self.iFrame~=0 then self.iFrame=0 end
    end,
    mouseUp = function(self)
      gfx.setcursor(curArrow)
    end
    }

  return container
end

function El:scrollbar(props) -- just y-axis for now

  props = props or {}
  local scrollbarW, scrollbarX, scrollbarY, wheelGearing = props.w or 14, props.x or -14, props.y or 0, props.wheelGearing or 3
  local scrollTarget = props.scrollTarget or props.parent  -- Element that has isScrollbarParentY=true
  local minThumbH = (props.minThumbH or 10)*scaleMult  -- don't crush this, grabbing a sliver is annoying
  
  local scrollbar = El:rect{parent=props.parent, drawBlock=props.drawBlock, boundElCandidate=props.boundElCandidate, x=scrollbarX, y=scrollbarY, w=scrollbarW, h=0,  l={toEdge, props.parent, 'right', 1}, 
    b={toEdge, props.parent, 'bottom', 1}, interactive = false, ignoreScrollY=true, iType=3, col=props.bgCol or {0,0,0,75}, offStage=true, scrollTarget=scrollTarget, minThumbH=minThumbH,
    onArrange = function(self)
      local parentH, parentScrollableH = self.scrollTarget.arrH or self.scrollTarget.h, self.scrollTarget.scrollableH or 0

      if parentH < parentScrollableH then 
        if self.offStage==true then self:setOffStage(false); doArrange = true; return end
        self.scrollDiff = math.max(math.floor(parentH * (parentH / parentScrollableH)), self.minThumbH)
        self.scrollRange = parentScrollableH - parentH
        self.scrollScale = self.scrollRange / ((self.arrH or self.h) - self.scrollDiff)
        self.scrollTarget.scrollContentH = parentScrollableH -- parentScrollableH might be a big oversized scrollBuffer
      else 
        self:setOffStage(true) -- hide the scrollbar
        self.scrollTarget.scrollContentH, self.scrollTarget.scrollY = parentH, 0
        self.scrollScale, self.scrollRange = nil, nil
      end
      
      self.scrollTarget.scrollableH = 0 -- reset that so it recalculates next time
    end
  }
    
  scrollbar.bar = El:rect{parent=scrollbar, x=0, y=0, w=scrollbarW, h=20, img=props.img or 'scrollbar_v', col={0,0,255,0}, iType=3,  offStage=true,
    onArrange = function(self)
      self.arrH, self.scaledH = self.parent.scrollDiff, self.parent.scrollDiff
      if self.parent.scrollScale and self.parent.scrollScale~=0 then self:onValueChange(0, false) end
    end,
    onDrag = function(dX, dY, self) self:onValueChange(dX - dY, true) end,
    mouseWheel = function(self, wheel_amt)
      if wheel_amt then self:onValueChange(wheel_amt * wheelGearing, false) end
    end,
    
    onValueChange = function(self, dVal, isDrag)
      if not self.parent.scrollScale or self.parent.scrollScale==0 then return end
      if dVal==0 and isDrag==true then  self.initDragVal = self.parent.scrollTarget.scrollY end -- reset the drag
      local oldArrY = self.arrY -- remember where the thumb was so that can be dirtied after the move
      if isDrag~=true then 
        self.initDragVal = nil
        self.parent.scrollTarget.scrollY = toNearestPixel(math.Clamp(self.parent.scrollTarget.scrollY + (dVal*self.parent.scrollScale), -1*self.parent.scrollRange, 0))
      else self.parent.scrollTarget.scrollY = toNearestPixel(math.Clamp(self.initDragVal + (dVal*self.parent.scrollScale), -1*self.parent.scrollRange, 0))
      end
      self.arrY = (-1*self.parent.scrollTarget.scrollY / self.parent.scrollScale) + self.parent.arrY
      if oldArrY then self:addToDirtyZone(self.arrX, oldArrY, self.arrW, self.arrH) end -- dirty the old position
      self:addToDirtyZone() -- dirty the new position
    end
  }
  
  return scrollbar
end


---- TRACK NOTES ----

function measureNoteHeight(str, wrapW, style, lineSpacing, paragraphSpacing) -- wrap str at wrapW, return total height (+ the wrapped lines)
  gfx.setfont(style)
  local wrapped = textWrap(str, wrapW)
  local paraSpace = (notesParagraph==1) and paragraphSpacing or lineSpacing
  return sumWrappedHeight(wrapped, lineSpacing, paraSpace), wrapped
end

trackNoteBuffer = {lo=buffIdx.trackNoteLo, hi=buffIdx.trackNoteHi, nextIdx=buffIdx.trackNoteLo}


function El:trackNoteText(props) 
  props = props or {}
  local note = self:rect(props)
  note.scrollY, note.scrollableH = 0, 0

  note.onArrange = function(self)
    if not self.arrW or self.arrW <= 0 then return end
    local windowH = self.arrH or 0
    local style = self.textStyle + textScaleOffs
    local textW = (self.arrW or 0)/scaleMult - 2*textPadding -- unscaled text width
    local totalH = measureNoteHeight(self.noteStr, textW*scaleMult, style, self.lineSpacing, self.paragraphSpacing)*scaleMult
    self.overflow = totalH > windowH
    if self.overflow then totalH = measureNoteHeight(self.noteStr, (textW-16)*scaleMult, style, self.lineSpacing, self.paragraphSpacing)*scaleMult end -- reserve the scrollbar gutter and re-wrap
    self.totalTextH = totalH

    self.scrollableH = self.overflow and totalH or 0 -- El:scrollbar reads this; 0 hides the bar
    local maxScroll = math.max(0, totalH - windowH)
    self.scrollY = math.Clamp(self.scrollY or 0, -maxScroll, 0) -- keep the internal scroll in range
    local sig = table.concat({self.noteStr, math.floor(self.arrW), self.textStyle, math.floor(totalH), notesParagraph, scaleMult, tostring(self.overflow), self.textCol[1], self.textCol[2], self.textCol[3], self.textCol[4] or 255}, '|')
    if sig ~= self.bufSig then self.bufferDirty, self.bufSig = true, sig end -- if any of that^^ stuff has changed then dirty the buffer, and update bufSig
  end

  note.onReaperChange = function(self)
    if reaper.ValidatePtr(self.track, 'MediaTrack*') then
      local ret, notes = reaper.GetSetMediaTrackInfo_String(self.track, 'P_NOTES', '', false)
      
      if notesColText == 1 and self.textCol then -- colorise text is on, check if the col has changed.
        local latestCol = getTrackCustomColor(self.track)
        if RGBNotSame(self.textCol, latestCol) then
          self.textCol = latestCol; self:addToDirtyZone()
        end
      end

      if self.bgTint then -- Dark style has the tinted colour background (looks like a folder strip but isn't); check if its colour has changed
        local newBg = trackStripFillCol(self.track)
        if RGBNotSame(self.bgCol, newBg) then self.bgCol = newBg; self.bufferDirty = true; self:addToDirtyZone() end
      end
      
      if ret and notes ~= self.noteStr then -- the text has changed
        self.noteStr, self.bufferDirty, doArrange = notes, true, true
        self:addToDirtyZone() 
      end
    end
  end

  note.doubleClick = function(self)
    local track = self.track
    deferAction(function() -- defer outside the runloop input handling so focus can leave to the notes window
      reaper.SetOnlyTrackSelected(track)
      reaper.Main_OnCommandEx(43704, 0, 0)
    end)
  end

  note.draw = function(self, offsetX, offsetY)
    offsetX, offsetY = offsetX or 0, offsetY or 0
    if self.offStage==true or self.parentClippedHidden==true then return end
    if self.parent and self.parent.parentClippedHidden == true then return end
    local w, windowH = math.floor(self.arrW or 0), math.floor(self.arrH or 0)
    if w<=0 or windowH<=0 then return end
    local scrollbarW = self.overflow and 16 or 0 -- 16 is the width of the scrollbar gutter
    local textW = (w/scaleMult) - 2*textPadding - scrollbarW -- same as measureNote

    if self.bufferDirty or not self.bufIdx then -- draw or redraw the note text into its very own buffer
      if not self.bufIdx then -- grab the next trackNote buffer index if there is one
        if trackNoteBuffer.nextIdx<=trackNoteBuffer.hi then 
          self.bufIdx = trackNoteBuffer.nextIdx
          trackNoteBuffer.nextIdx = trackNoteBuffer.nextIdx + 1 
        end
      end
      if self.bufIdx then
        local bufferH = math.max(math.ceil((self.totalTextH or 0) + textPadding*scaleMult), windowH)
        gfx.setimgdim(self.bufIdx, w, bufferH)
        gfx.dest, gfx.mode = self.bufIdx, 0
        if self.bgImg then 
          local img = getImage(scaleToDrawImg(self.bgImg))
          local imgW, imgH = gfx.getimgdim(img)
          local srcX, srcY = 0, 0
          if bufferPinkValues[img] then srcX, srcY, imgW, imgH = 1, 1, imgW-2, imgH-2 end -- chop off the pink border

          if self.bgTile then -- which they all do at the moment
            for tileY = 0, bufferH-1, imgH do 
              for tileX = 0, w-1, imgW do  gfx.blit(img, 1, 0, srcX, srcY, imgW, imgH, tileX, tileY, imgW, imgH)  end 
            end
          else gfx.blit(img, 1, 0, srcX, srcY, imgW, imgH, 0, 0, w, bufferH)
          end

        else 
          setCol(scriptBGcol); gfx.a = 1; gfx.rect(0, 0, w, bufferH, 1)
          if self.bgCol then setCol(self.bgCol); gfx.rect(0, 0, w, bufferH, 1) end
        end
        text(self.noteStr, textPadding*scaleMult, 0, textW*scaleMult, bufferH, 0, self.textCol, self.textStyle + textScaleOffs, self.lineSpacing, false, true, nil, self.paragraphSpacing) -- draw the whole thing, no clipping
        self.bufferDirty = nil
      end
      gfx.dest = drawTarget -- stop doing this 'putting the buffer back' thing
    end

    local scrollY = 0
    if self.scrollParentY and not drawingScrollBuffer then scrollY = self.scrollParentY.scrollY end -- the strip's own (content) scroll; skipped while filling the content buffer
    local destX, destY = (self.arrX or 0) - offsetX, (self.arrY or 0) + scrollY - offsetY

    if self.bufIdx then -- blit the buffer to the screen, offset by scrollY and clipped
      local srcY = -math.floor(self.scrollY or 0)
      local bufferW, bufferH = gfx.getimgdim(self.bufIdx)
      local sliceH = math.min(windowH, bufferH - srcY)
      if sliceH > 0 then gfx.blit(self.bufIdx, 1, 0, 0, srcY, w, sliceH, destX, destY, w, sliceH) end
    else -- more than 200 track notes, wow well done. The rest will get drawn directly.
      msg('tell WhiteTie that 200 notes buffers was not enough')
      text(self.noteStr, destX + textPadding*scaleMult, destY + math.floor(self.scrollY or 0), textW*scaleMult, windowH, 0, self.textCol, self.textStyle + textScaleOffs, self.lineSpacing, false, true, nil, self.paragraphSpacing, true, destY, windowH)
    end
    
  end
  return note
end

---------- POPULATE ----------

function trackTotalH(track) return reaper.GetMediaTrackInfo_Value(track, "I_WNDH") * pixelScale end

function envHasOwnLane(env) -- returns true if env is not in the track media lane or hidden
  local _, showLane = reaper.GetSetEnvelopeInfo_String(env, 'SHOWLANE', '', false)
  local _, visible = reaper.GetSetEnvelopeInfo_String(env, 'VISIBLE', '', false)
  return showLane == '1' and visible ~= '0'
end

function getMaxPinnedY()
  local showHiddenTracks, showPinnedTracks = reaper.GetToggleCommandStateEx(0, 43574), 1-reaper.GetToggleCommandStateEx(0, 43573)
  if showPinnedTracks==0 then return 0 end
  local maxPinnedY = 0
  local function increaseMaxY(track)
    if reaper.GetMediaTrackInfo_Value(track, "B_TCPPIN")<=0 then return end
    local rawTrackY = getTrackYPos(track)
    local totalY = (rawTrackY / scaleMult) + trackTotalH(track) / scaleMult
    if totalY > maxPinnedY then maxPinnedY = totalY end
  end
  if reaper.GetMasterTrackVisibility()&1~=0 then increaseMaxY(reaper.GetMasterTrack(0)) end
  for i = 0, reaper.CountTracks(0) - 1 do
    local track = reaper.GetTrack(0, i)
    if reaper.GetMediaTrackInfo_Value(track, "B_SHOWINTCP")>0 or showHiddenTracks==1 then increaseMaxY(track) end -- skip hidden tracks
  end
  return maxPinnedY
end

currentPageIsScrollBuffer = false -- set true at populate if the page (e.g. folders) this page uses the "scrolling buffer plus pinned buffer" setup


function populate(page)

  --msg('populate')
  themeTitle = getCurrentTheme()
  scriptBGcol = {51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100)}
  if canvas then canvas:purge() end
  
  canvas = El:rect{parent = 'none',scaledW=gfx.w, scaledH=gfx.h, innerPadding = 0, excludeFromDirtyZone=true, -- its not this that draws scriptBGcol, that's a compositing fiddle
    onGfxResize = function()
      canvas.scaledW, canvas.scaledH = math.floor(gfx.w), math.floor(gfx.h)
      doArrange = true
    end
    }


  if page == 'sends' or nil then
  
    currentPageIsScrollBuffer = true -- this page uses the "scrolling buffer plus pinned buffer" setup
    linksPanel=nil
    if trackContainer then trackContainer:purge() end
    trackContainer = El:rect{drawBlock=drawBlockIndex.content, y=rulerHeight or 0, col=scriptBGcol, r={toEdge, canvas, 'right', 1}, b={toEdge, canvas, 'bottom', 1}, interactive = false, excludeFromDirtyZone=true,
      isScrollbarParentY=true, scrollY=0,
      onArrange = function(self)
        drawBlockBoundsEls[drawBlockIndex.content] = self -- trackContainer is the content block's boundsElement.

        if self.stripByTrack then -- content-space layout: accumulate each scrolling (non-pinned/hidden) track's contentY/centerY, and the total scrollContentH
          local runningContentY = accumulateTrackContentYs(self) -- writes to each strip its contentY and centerY, then returns the total content height
          self.scrollContentH = math.max(runningContentY, gfx.h) -- the value runningContentY once all the track Hs have been added up, make that the buffer size
        end
        if activelyResizingH and resizeInitialYHs then -- 3-slice resizing: feed scrollContentH from the start of the resize so they don't keep redrawing
          self.scrollContentH = resizeInitialYHs.scrollContentH or self.scrollContentH
        else setScrollYFromReaper(self) -- else follow Reaper's TCP scroll
        end
      end,

      onReaperChange = function()
        for i = 0, reaper.CountTracks(0) - 1 do
          local track = reaper.GetTrack(0, i)
          if reaper.IsTrackSelected(track)==true then
            firstSelectedTrack = track
            break
          end
        end
        
        if reaper.ValidatePtr(firstSelectedTrack, 'MediaTrack*')==true then -- count sends, receives and masterParent to know if one has been added or removed.
          if displayedTrack==nil then displayedTrack = {} end
          displayedTrack.sendsCount = reaper.GetTrackNumSends(firstSelectedTrack, 0)
          displayedTrack.receivesCount = reaper.GetTrackNumSends(firstSelectedTrack, -1)
          displayedTrack.masterParentSend = reaper.GetMediaTrackInfo_Value(firstSelectedTrack, "B_MAINSEND")
          if displayedTrack.sendsCount ~= displayedTrack.sendsCountOld or displayedTrack.receivesCount ~= displayedTrack.receivesCountOld or displayedTrack.masterParentSend ~= displayedTrack.masterParentSendOld then
            doPopulate = true
            displayedTrack.sendsCountOld = displayedTrack.sendsCount
            displayedTrack.receivesCountOld = displayedTrack.receivesCount
            displayedTrack.masterParentSendOld = displayedTrack.masterParentSend
          end
        end
        
        if firstSelectedTrack~=nil and (oldFirstSelectedTrack == nil or firstSelectedTrack ~= oldFirstSelectedTrack) then
          doPopulate = true
          oldFirstSelectedTrack = firstSelectedTrack
        end
      end,
      
      onDpiChange = function(self)
        doPopulateTracks = true
        doArrange = true
      end
      }
      
    
    trackContainer.children = nil 
    local maxPinnedTrackY = getMaxPinnedY() -- returns the compensation height for any pinned tracks and their envs
    local showPinnedTracks = 1-reaper.GetToggleCommandStateEx(0, 43573)
    local _, tcSpacerSizePref = reaper.get_config_var_string('trackgapmax')
    trackContainer.spacerSizePref = tonumber(tcSpacerSizePref) or 16 -- used by the content-space contentY accumulation in onArrange
    trackContainer.stripByTrack = {} -- a table of pointers to each strip, keyed by Reaper track pointer, so the onArrange contentY loop can find them
    
    drawBlockBoundsEls[drawBlockIndex.pinned] = nil -- clear pinned block's bounds element until needed
    if showPinnedTracks==1 then -- create the pinned block FIRST, because the sends strips parent to it
      pinnedTrackContainer = El:rect{ parent=trackContainer, drawBlock=drawBlockIndex.pinned, screenY=0, ignoreScrollY=true, h=maxPinnedTrackY+10, r={toEdge, canvas, 'right', 1}, col=scriptBGcol,
        onArrange = function(self)
          drawBlockBoundsEls[drawBlockIndex.pinned] = self
          local newScaledH = (getMaxPinnedY() + 10) * scaleMult
          if newScaledH ~= self.scaledH then -- pinned area is being resized
            self.scaledH, self.arrH = newScaledH, newScaledH
            dirtyZoneTheWholeBlock(self.drawBlock)
            doArrange = true
          end
        end}
    end
    
    local function createTrackStrip(track, trackIdx) -- builds one strip (and its divider) for a track, puts it in the pinned or scrolling block, then registers it in stripByTrack
      local tcp_h = reaper.GetMediaTrackInfo_Value(track, "I_TCPH") * pixelScale
      local thisYPadding = 2 * scaleMult
      if tcp_h > (29 * scaleMult) then thisYPadding = 3 * scaleMult end -- do the y-axis squeeze
      if tcp_h > (30 * scaleMult) then thisYPadding = 4 * scaleMult end
      local B_TCPPIN = reaper.GetMediaTrackInfo_Value(track, "B_TCPPIN")
      local isPinned = (B_TCPPIN>0 and showPinnedTracks==1)
      local stripParent = (isPinned and pinnedTrackContainer) or trackContainer

      local strip = El:trackStrip{ parent=stripParent, track=track, trackIdx=trackIdx, scaledH=trackTotalH(track), col=scriptBGcol, trackColFill=true, scaledYInnerPadding=thisYPadding,
        stripByTrack=trackContainer.stripByTrack}
      local div = El:rect{parent=strip, x=-6, y=-1, h=1, r={toEdge, trackContainer, 'right', 1}, t={toEdge, strip, 'bottom', 1}, interactive=false, col={0,0,0,75} }
    end
    
    if reaper.GetMasterTrackVisibility() & 1 ~= 0 then createTrackStrip(reaper.GetMasterTrack(0), -1) end -- master track has trackIdx -1
    for i = 0, reaper.CountTracks(0) - 1 do createTrackStrip(reaper.GetTrack(0, i), i) end
    
    accumulateTrackContentYs(trackContainer) -- writes to each strip its contentY and centerY
    
    
    
    ---populate cables--- 
  
    if reaper.ValidatePtr(firstSelectedTrack, 'MediaTrack*')==true then

      local function spawnCable(o)
        local dstTrack = o.thisSendTrack or o.thisReceiveTrack or o.masterDstTrack
        local srcBlock, dstBlock = anchorBlock(firstSelectedTrack), anchorBlock(dstTrack)
        
        if srcBlock == dstBlock then -- both ends are in the same buffer: one normal cable
          o.parent, o.pieceBlock = (srcBlock=='pinned' and pinnedTrackContainer) or trackContainer, srcBlock
          if srcBlock == 'pinned' then
            local sY = trackCableAnchor(firstSelectedTrack)
            local dY = trackCableAnchor(dstTrack)
            if sY and dY then o.forceInverted = not (sY < dY) end
          end
          Cable(o)

        else -- on endpoint is in the pinned buffer, the other is in the scrolling buffer: represent by drawing two cables, one in each buffer, each clipped to its own block
          local contentPiece, pinnedPiece = {}, {}
          for k,v in pairs(o) do contentPiece[k], pinnedPiece[k] = v, v end
          contentPiece.parent, contentPiece.pieceBlock = trackContainer, 'content'
          contentPiece.forceInverted = (dstBlock=='pinned') -- pinned end is always the top; invert direction when the pinned end is the destination and not pinnedFlipper flipped
          pinnedPiece.parent, pinnedPiece.pieceBlock, pinnedPiece.pinnedFlipper = pinnedTrackContainer, 'pinned', true -- the pinned piece flips up/down as the scrolling end scrolls past
          Cable(contentPiece)
          Cable(pinnedPiece)
        end
      end
      
      routings = {} -- a table of all the routings (master/parent, sends, receives), so cables can be drawn in the correct order
      local firstSelectedStrip = trackContainer.stripByTrack and trackContainer.stripByTrack[firstSelectedTrack]
      local firstSelectedTrack_centerY, firstSelectedTrack_contentTop = (firstSelectedStrip and firstSelectedStrip.centerY and (firstSelectedStrip.centerY - (10*scaleMult))) or 0, (firstSelectedStrip and firstSelectedStrip.contentY) or 0
      local _, firstSelectedTrack_name = reaper.GetTrackName(firstSelectedTrack)
      local xSpaceAbove, xSpaceBelow, xSpaceMasterParent, xSpaceReceivesAbove, xSpaceReceivesBelow, aboveBelowTogetherYOffs, xSpaceAllSends = 0, 0, 0, 0, 0, 0, 0
    
      local masterParentTrack_y = nil
      local masterParentTrack = reaper.GetParentTrack(firstSelectedTrack) or ((reaper.GetMasterTrackVisibility() & 1)~=0 and reaper.GetMasterTrack(0))
      if masterParentTrack and msr.showMaster==1 then
        if displayedTrack.masterParentSend>0 then
          _, masterParentsendName = reaper.GetTrackName(masterParentTrack)
          local masterParentTrack_centerY = trackContentCenterY(masterParentTrack) - (10*scaleMult) 
          local thisCableCol = cableCols.master
          if cableUseCCol.master==1 then
            local masterParentTrackCol = getTrackCustomColor(masterParentTrack)
            if masterParentTrackCol then
              thisCableCol = masterParentTrackCol
            end
          end 
          routings.masterParent = {sendName = masterParentsendName, centerY=masterParentTrack_centerY, thisCableCol=thisCableCol}
        end
      end
      
      
      local function tabulateRoutings(count, routingType) 

        local theseRoutings = {}
        for i = 0, count - 1 do
          local name, track, cableCol, cableStyle
          if routingType == 'send' then
            _, name = reaper.GetTrackSendName(firstSelectedTrack, i)
            track = reaper.GetTrackSendInfo_Value(firstSelectedTrack, 0, i, 'P_DESTTRACK')
          else -- else it is a receive
            _, name = reaper.GetTrackReceiveName(firstSelectedTrack, i)
            track = reaper.GetTrackSendInfo_Value(firstSelectedTrack, -1, i, 'P_SRCTRACK')
          end
          
          if reaper.ValidatePtr(track, 'MediaTrack*') then
            local track_centerY = trackContentCenterY(track) - (10*scaleMult) -- 10px is half a socket
            local chanIdx
            cableCol, cableStyle, chanIdx = getCableColStyle(routingType, i, track) 
            if track_centerY > firstSelectedTrack_contentTop then -- cable goes down
              if not theseRoutings.below then theseRoutings.below = {} end
              table.insert(theseRoutings.below, {name=name, centerY=track_centerY, cableCol=cableCol, cableStyle=cableStyle, track=track, chanIdx=chanIdx, idx=i})
            else
              if not theseRoutings.above then theseRoutings.above = {} end -- cable goes up
              table.insert(theseRoutings.above, {name=name, centerY=track_centerY, cableCol=cableCol, cableStyle=cableStyle, track=track, chanIdx=chanIdx, idx=i})
            end
          end
          
        end
        return theseRoutings
      end
      
      if displayedTrack.sendsCount>0 and msr.showSend==1 then routings.sends = tabulateRoutings(displayedTrack.sendsCount, 'send') end -- add sends to the routings table
      if displayedTrack.receivesCount>0 and msr.showReceive==1 then routings.receives = tabulateRoutings(displayedTrack.receivesCount, 'receive') end -- add receives to the routings table
      
      if routings.sends and routings.sends.above then
        xSpaceAbove = #routings.sends.above * 10
        if routings.sends.below then aboveBelowTogetherYOffs=2 else aboveBelowTogetherYOffs=0 end
        for i = #routings.sends.above, 1, -1 do -- iterate 'above' sends backwards so nearest one gets drawn first
          spawnCable{ w=30 + ((#routings.sends.above-i)*10), srcYOffset = -aboveBelowTogetherYOffs,
            startY=firstSelectedTrack_centerY, endY=routings.sends.above[i].centerY, 
            cableCol=routings.sends.above[i].cableCol, thisSendTrack=routings.sends.above[i].track, 
            cableStyle=routings.sends.above[i].cableStyle, chanIdx=routings.sends.above[i].chanIdx, idx=routings.sends.above[i].idx }

        end
      end
      
      if routings.sends and routings.sends.below then
        xSpaceBelow = #routings.sends.below * 10
        if routings.sends.above then aboveBelowTogetherYOffs=2 else aboveBelowTogetherYOffs=0 end 
        for i,v in ipairs(routings.sends.below) do
          spawnCable{ w=20 + (i*10), startY=firstSelectedTrack_centerY, endY=v.centerY, srcYOffset = aboveBelowTogetherYOffs,
            cableCol=routings.sends.below[i].cableCol, thisSendTrack=routings.sends.below[i].track, 
            cableStyle=routings.sends.below[i].cableStyle, chanIdx=routings.sends.below[i].chanIdx, idx=routings.sends.below[i].idx }
        end

      end
      
      xSpaceAllSends = math.max(xSpaceAbove, xSpaceBelow)
      if routings.masterParent then -- make the Master Parent cable
        spawnCable{ w=xSpaceAllSends + 30, startY=firstSelectedTrack_centerY, endY=routings.masterParent.centerY,
          cableCol=routings.masterParent.thisCableCol, cableType='master', cableStyle = cableStyles[cableStyleAssign['master']], masterDstTrack=masterParentTrack}
        xSpaceMasterParent = 10
      end 
      
      if routings.receives then 
        local arrowParent = (anchorBlock(firstSelectedTrack)=='pinned' and pinnedTrackContainer) or trackContainer -- the shared receives arrow lives in whichever block the selected track is in
        local receivesArrow = El:rect{parent = arrowParent, x=-1*(xSpaceAllSends + xSpaceMasterParent+40), l={toEdge, canvas, 'right', 1}, scaledY=firstSelectedTrack_centerY, w=10, h=20,
          img=cableStyles[cableStyleAssign['receive']].prefix..'h_arrow', maskedCol=cableCols.receive } -- one single arrow for the end of all the receives cables
        receivesArrow.onArrange = function(self) -- screen-anchor follower: project the selected track'scentre into this block's space, so it tracks scroll, pinning and 3-slice resizes
          local anchorY = trackCableAnchor(firstSelectedTrack)
          if not anchorY then return end
          local scroll = (self.scrollParentY and self.scrollParentY.scrollY) or 0
          self.arrY = anchorY-scroll -- offset scroll from the y (scroll is already set 0 for pinned tracks)
        end 
        
        if routings.receives.above then 
          xSpaceReceivesAbove = #routings.receives.above * 10
          if routings.receives.below then aboveBelowTogetherYOffs=2 else aboveBelowTogetherYOffs=0 end
          for i = #routings.receives.above, 1, -1 do -- iterate 'above' sends backwards so nearest one gets drawn first
            spawnCable{ x=(xSpaceAllSends + xSpaceMasterParent)*-1 -20, w= 20 + ((#routings.receives.above-i+1)*10),
              startY=firstSelectedTrack_centerY, endY=routings.receives.above[i].centerY, srcYOffset = -aboveBelowTogetherYOffs, cableCol=routings.receives.above[i].cableCol,
              cableReverse=true, cableStyle=routings.receives.above[i].cableStyle,  thisReceiveTrack=routings.receives.above[i].track, chanIdx=routings.receives.above[i].chanIdx, idx=routings.receives.above[i].idx}
          end
        end
      
        if routings.receives.below then
          xSpaceReceivesBelow = #routings.receives.below * 10
          if routings.receives.above then aboveBelowTogetherYOffs=2 else aboveBelowTogetherYOffs=0 end
          for i,v in ipairs(routings.receives.below) do
            spawnCable{ x=(xSpaceAllSends + xSpaceMasterParent)*-1 -20, w= 20 + (i*10), startY=firstSelectedTrack_centerY, endY=v.centerY, srcYOffset = aboveBelowTogetherYOffs,
              cableCol=routings.receives.below[i].cableCol, cableReverse=true, cableStyle=routings.receives.below[i].cableStyle,
              thisReceiveTrack=routings.receives.below[i].track, chanIdx=routings.receives.below[i].chanIdx, idx=routings.receives.below[i].idx}
          end
        end
      
      end
      
      --linksPanel
      
      xSpaceAllReceives = math.max(xSpaceReceivesAbove or 0, xSpaceReceivesBelow or 0)
      if xSpaceAllReceives>0 then xSpaceAllReceives = xSpaceAllReceives+20 end -- if there are any receives, it will also be using space for the arrow
      local pitchH = 32

      linksPanel = El:rect{parent=canvas, drawBlock=drawBlockIndex.overlayContent, x=0, y=0, w=(xSpaceAllReceives + xSpaceAllSends + xSpaceMasterParent +30)*-1, r={toEdge, canvas, 'right', 1},
        h=0, col=scriptBGcol, col={255,0,0,0}, interactive = false, offStage = true, ignoreParentClippedHidden = true }

      linksPanel.onArrange = function(self)
        if not reaper.ValidatePtr(firstSelectedTrack, 'MediaTrack*') then return end
        local screenTop = getTrackScreenY(firstSelectedTrack) -- get the scrren position of firstSelectedTrack, which may very well be on the scrolling block
        if not screenTop then return end
        local tcpH = reaper.GetMediaTrackInfo_Value(firstSelectedTrack, 'I_TCPH') * pixelScale
        self.arrY = toNearestPixel(screenTop + (tcpH * 0.5) - ((self.arrH or self.h or 0) * 0.5))
      end

      linksPanel.buildLinks = function(self, sourceTrack)
        if self.children then
          for _, c in pairs(self.children) do c:purge() end -- new every time
          self.children = nil
        end

        if recentSendTargets then
          for i = #recentSendTargets, 1, -1 do
            if reaper.ValidatePtr2(0, recentSendTargets[i], 'MediaTrack*')~=true then table.remove(recentSendTargets, i) end
          end
          while #recentSendTargets > maxRecentSendTargets.value do table.remove(recentSendTargets, 1) end
          if #recentSendTargets==0 then recentSendTargets = nil end
        end
        local popularSends = findPopularSends(sourceTrack)

        local recents = {}
        for _, track in ipairs(recentSendTargets or {}) do
          local isPopular = false
          for _, v in ipairs(popularSends) do if v.track==track then isPopular=true; break end end
          if not isPopular and track~=sourceTrack then recents[#recents+1] = track end
        end

        local recentSendTargetsH, divH = 0, 0
        if #recents > 0 then recentSendTargetsH = #recents * pitchH; divH = 8 end
        local popularSendsH = #popularSends * pitchH
        self.h = recentSendTargetsH + popularSendsH + divH
        self:scaleDimensions()

        gfx.setfont(3 + textScaleOffs) -- gonna measure some strings, yeah?
        local longestPopularTrackName = findLongestTrackName(popularSends)/scaleMult
        local longestRecentTrackName = 0

        if #recents > 0 then
          longestRecentTrackName = findLongestTrackName(recents)/scaleMult
          for i, track in ipairs(recents) do
            El:linkSlot{parent=self, x=0, y=(i-1)*pitchH, w=0, h=pitchH, track=track, longestTrackName=longestRecentTrackName }
          end
        end

        if recentSendTargetsH>0 then
          local divW = math.max(longestPopularTrackName, longestRecentTrackName)
          El:rect{parent=self, x=-30-divW, y=recentSendTargetsH+3, w=divW+12, h=1, l={toEdge, self, 'right', 1}, col={255,255,255,50}, interactive=false} -- div
        end

        for i, v in ipairs(popularSends) do
          El:linkSlot{parent=self, x=0, y=recentSendTargetsH + divH + (i-1)*pitchH, w=0, h=pitchH, r={toEdge, self, 'right', 1}, track=v.track, longestTrackName=longestPopularTrackName}
        end
        doArrange = true
      end

    end
    
    
    ---populate sockets---
    
    for i = 0, reaper.CountTracks(0) - 1 do
      local track = reaper.GetTrack(0, i)
      local strip = trackContainer.stripByTrack and trackContainer.stripByTrack[track]
      local isPinned = strip and strip.drawBlock == drawBlockIndex.pinned
      
      if strip and not isPinned and strip.centerY then -- its a scrolling track, do a content-space socket. If strip.centerY is nil then its hidden.
        local sk = El:socket{parent=trackContainer, x=-20, scaledY=strip.centerY - (10*scaleMult), l={toEdge, canvas, 'right', 1}, track=track} --10px is half a socket
        sk.onArrange = function(self) -- content-space positioning
          local st = trackContainer.stripByTrack[self.track]
          if st and st.centerY then
            self.scaledY = st.centerY - (10*scaleMult)
            self.arrY = (self.parent.arrY or 0) + st.centerY - (10*scaleMult) -- screen-space arrY from the parent arrY plus my content-space centerY, 10px is half a socket
          end
        end

      elseif isPinned and pinnedTrackContainer then -- else its a pinned track
        local sk = El:socket{parent=pinnedTrackContainer, x=-20, screenY=0, l={toEdge, canvas, 'right', 1}, track=track}
        sk.onArrange = function(self)
          local st = trackContainer.stripByTrack and trackContainer.stripByTrack[self.track]
          if st and st.arrY and st.cachedTcpH then self.arrY = st.arrY + math.floor(0.5*st.cachedTcpH) - (10*scaleMult) end -- 10 is half a socket
        end
        
      else -- else its hidden. 
        
      end

    end

    

    
    ---floatPanel---
    
    floatPanelAnchor = El:rect{parent=canvas, drawBlock=drawBlockIndex.overlayImg, x=-2, y=-12, w=24, h=24, col={0,0,0,0}, interactive = false, ignoreParentClippedHidden=true} 
    floatPanel = El:circle{parent=floatPanelAnchor, drawBlock=drawBlockIndex.overlayContent, x=0, y=0, w=24, h=24, col=scriptBGcol, interactive = false,
      onReaperChange = function(self, parentEl, cableType, SRidx, rangedVal, col, chanIdx)
        
        if type(rangedVal)=='number' then -- no need to fetch values, they're being provided
          self.lastSRidx, self.lastCableType, floatPanelAnchor.y = SRidx, cableType, -12 
          floatPanelSweepIndicator.col, floatPanelColMask.maskedCol = col, col
          floatPanelAnchor.parent, floatPanelAnchor.t = parentEl, nil
          floatPanelSweepIndicator.value.value = sendVol_to_value(rangedVal)
          floatPanelSweepIndicator:onReaperChange()
          floatPanelMute:onReaperChange()
          
          if parentEl.arrY and parentEl.arrH then 
            local cableScroll = (parentEl.scrollParentY and parentEl.scrollParentY.scrollY) or 0
            local cableScreenTop = parentEl.arrY + cableScroll
            local centreOfVisible = toNearestPixel((math.max(cableScreenTop, 0) + math.min(cableScreenTop + parentEl.arrH, gfx.h))/2)
            floatPanelAnchor.y = (centreOfVisible - parentEl.arrY) / scaleMult - 12 -- -12 is half the 24px panel
          else floatPanelAnchor.t = {toEdge, parentEl, 'parentBottom', 0.5} -- fallback to prevent whinging if the cable hasn't been arranged yet
          end

          local chanSuffix = ''
          if chanIdx>=2 then chanSuffix = ' ('..(chanIdx+1)..'/'..(chanIdx+2)..')' end
          local thisSRName = ''
          local minLength = 60*scaleMult
          
          if cableType == 'master' then   
            local parentTrack = reaper.GetParentTrack(firstSelectedTrack) -- returns nil if the parent track is the master
            if parentTrack then _, thisSRName = reaper.GetTrackName(reaper.GetParentTrack(firstSelectedTrack)) -- parentTrack is a track, not the master
            else thisSRName = 'MASTER'
            end 
            floatPanelHeading.text.str = 'PARENT SEND to'
            minLength = 86*scaleMult
          elseif cableType == 'send' then 
            _, thisSRName = reaper.GetTrackSendName(firstSelectedTrack, self.lastSRidx)
            floatPanelHeading.text.str = 'SEND to'
          elseif cableType == 'receive' then
            _, thisSRName = reaper.GetTrackReceiveName(firstSelectedTrack, self.lastSRidx)
            floatPanelHeading.text.str = 'RECEIVE from'
            minLength = 86*scaleMult
          end

          gfx.setfont(2 + textScaleOffs)
          floatPanelTrackName.text.str = (thisSRName or '')..chanSuffix

          local nameLength = gfx.measurestr(floatPanelTrackName.text.str) + 14*scaleMult
          gfx.setfont(1 + textScaleOffs)
          local valueLength = gfx.measurestr('-145.00') + 12*scaleMult + floatPanelTrackValue.unitsText.w*scaleMult - 8
          local srNameLength = toNearestPixel(math.max(nameLength, valueLength, minLength))
          floatPanelHeading.scaledX, floatPanelTrackValue.scaledX, floatPanelTrackName.scaledX = srNameLength*-1, srNameLength*-1, srNameLength*-1
          floatPanelMute.scaledX = srNameLength*-1
          floatPanelHeading.scaledW, floatPanelTrackValue.scaledW,  floatPanelTrackName.scaledW = srNameLength, srNameLength, srNameLength
          floatPanelBg.scaledX =  (srNameLength+6)*-1 
          floatPanelBg.scaledW = srNameLength+(33*scaleMult)
          floatPanelColMask.scaledX = (srNameLength+1)*-1 
          floatPanelColMask.scaledW = srNameLength+(24*scaleMult)

          floatPanelTrackValue.valueText.text.str = tonumber(string.format("%.2f",20 * math.log(rangedVal, 10)));  floatPanelTrackValue:addToDirtyZone()
          floatPanelAnchor:scaleDimensions()
          floatPanel:scaleDimensions()
          floatPanelMute:getValue()
          doArrange = true
          
        else -- a track is selected, float panel is attached, possibly new onReaperChamge values from reaper need fetching
          if firstSelectedTrack and self.lastSRidx~=nil then
            local floatPaneldisplayVal
            if self.lastCableType == 'master' then _, floatPaneldisplayVal = reaper.GetTrackUIVolPan(firstSelectedTrack)
            elseif self.lastCableType=='send' then  _, floatPaneldisplayVal = reaper.GetTrackSendUIVolPan(firstSelectedTrack, self.lastSRidx)
            else  _, floatPaneldisplayVal = reaper.GetTrackReceiveUIVolPan(firstSelectedTrack, self.lastSRidx)
            end
            
            if lastFloatPaneldisplayVal==nil or lastFloatPaneldisplayVal~=floatPaneldisplayVal then
              --msg('floatPaneldisplayVal '..floatPaneldisplayVal..' is not '..(lastFloatPaneldisplayVal or 'none'))
              floatPanelSweepIndicator.value.value = sendVol_to_value(floatPaneldisplayVal)
              floatPanelSweepIndicator:onReaperChange()
              floatPanelTrackValue.valueText.text.str = tonumber(string.format("%.2f",20 * math.log(floatPaneldisplayVal, 10))); floatPanelTrackValue:addToDirtyZone()
              lastFloatPaneldisplayVal = floatPaneldisplayVal
            end
          end
        end
        
      end
    } 
    
    floatPanelBg = El:rect{parent=floatPanelAnchor, drawBlock=drawBlockIndex.overlayImg, x=-28, y=-16, w=56, h=58, col=scriptBGcol, col={255,0,0,0}, interactive = false, img='float_bg', ignoreParentClippedHidden=true} -- NB on the directDraw overlayImg block
    floatPanelSweepIndicator = El:sweepIndicator{parent=floatPanel, x=3, y=3, w=18, h=18, startAngleOffs=20, endAngleOffs=20, maskImg='sweepIndicator_mask'}
    floatPanelColMask = El:rect{parent=floatPanelAnchor, x=-23, y=-11, w=46, h=46, col=scriptBGcol, maskedCol={0,128,244}, col=nil, interactive = false, img='float_bg_mask', ignoreParentClippedHidden=true} 
    
    local darkBgCol, darkBgTextCol = {40,40,40,180}, {230,230,230,255}
    floatPanelHeading = El:rect({parent=floatPanel, x=-90, y=-10, w=93, h=14, interactive=false,
      text={style=1, align=6, str='SEND to', col=darkBgTextCol}, col=darkBgCol, ignoreParentClippedHidden=true })
    floatPanelMute = El:toggleValueButton{parent=floatPanel, x=-90, y=-10, w=14, h=14, img='mute', ignoreParentClippedHidden=true,
          getValue = function(self) 
            if not (floatPanel and floatPanel.lastSRidx and floatPanel.lastCableType) then return end
            local sendCategory = (floatPanel.lastCableType == 'receive') and -1 or 0
            return reaper.GetTrackSendInfo_Value(firstSelectedTrack, sendCategory, floatPanel.lastSRidx, 'B_MUTE')
          end,
          onToggle = function(self, currentValue)
            if not (floatPanel and floatPanel.lastSRidx and floatPanel.lastCableType) then return end
            local sendCategory = (floatPanel.lastCableType == 'receive') and -1 or 0
            reaper.SetTrackSendInfo_Value(firstSelectedTrack, sendCategory, floatPanel.lastSRidx, 'B_MUTE', 1-currentValue)
            self:onReaperChange()
            local cable = floatPanelAnchor.parent
            if cable and cable.onReaperChange then
              cable:onReaperChange()
              for _, ch in ipairs(cable.children) do
                if ch.maskedCol and ch.img then -- update the muted/unmuted colours on the masked elements
                  floatPanelSweepIndicator.col, floatPanelColMask.maskedCol = ch.maskedCol, ch.maskedCol
                  floatPanelSweepIndicator:onReaperChange() -- floatPanelSweepIndicator has its own complicated recolouring doodah, do that
                  floatPanelColMask:addToDirtyZone()
                  break
                end
              end

            end
          end
        } 
    floatPanelTrackName = El:rect({parent=floatPanel, x=-90, y=4, w=93, h=16, interactive=false,
      text={style=2, align=6, str='', col={40,40,40,255}}, col={129,137,137,0}, ignoreParentClippedHidden=true })
    floatPanelTrackValue = El:readout({parent=floatPanel, x=-76, y=20, w=79, h=14, 
      text={style=1, align=6, str='', col=darkBgTextCol}, units={units='dB', style=1, col={200,200,200,188}}, col=darkBgCol, ignoreParentClippedHidden=true,
      doubleClick = function(self)
        if not (floatPanel and floatPanel.lastSRidx and floatPanel.lastCableType) then return end
        local currentVal
        if floatPanel.lastCableType == 'send' then  _, currentVal = reaper.GetTrackSendUIVolPan(firstSelectedTrack, floatPanel.lastSRidx)
        else  _, currentVal = reaper.GetTrackReceiveUIVolPan(firstSelectedTrack, floatPanel.lastSRidx)
        end
        local currentDB = 20 * math.log(currentVal, 10)
        
        local retval, user_input = reaper.GetUserInputs('Enter Value (dB)', 1, 'Value (-145dB to 12dB):', string.format("%.2f", currentDB))
        if retval then
          local newVal = tonumber(user_input)
          if newVal and newVal >= -145 and newVal <= 12 then
            local newLinear = 10^(newVal / 20)
            if floatPanel.lastCableType == 'send' then reaper.SetTrackSendUIVol(firstSelectedTrack, floatPanel.lastSRidx, newLinear, 0)
            else reaper.SetTrackSendInfo_Value(firstSelectedTrack, -1, floatPanel.lastSRidx, 'D_VOL', newLinear)
            end
            floatPanel:onReaperChange()
          else
            local retry = reaper.ShowMessageBox("Enter a value from -145dB to 12dB, retry?", 'Value out of range', 1)
            if retry == 1 then self:doubleClick() end
          end
        end
        
      end
      })
    floatPanelAnchor:setOffStage(true) -- hidden until a cable is clicked. 


  elseif page == 'folders' then

    currentPageIsScrollBuffer = true -- this page uses the "scrolling buffer plus pinned buffer" setup
    if trackContainer then trackContainer:purge() end
    
    trackContainer = El:rect{drawBlock=drawBlockIndex.content, y=rulerHeight or 0, col=scriptBGcol, r={toEdge, canvas, 'right', 1}, b={toEdge, canvas, 'bottom', 1}, interactive = false, excludeFromDirtyZone=true,
      isScrollbarParentY=true, scrollY=0,
      onArrange = function(self)
        drawBlockBoundsEls[drawBlockIndex.content] = self
        if self.stripByTrack then
          local runningContentY = accumulateTrackContentYs(self) -- writes to each strip its contentY and centerY, then returns the total content height
          self.scrollContentH = math.max(runningContentY, gfx.h) 
        end
        if activelyResizingH and resizeInitialYHs then -- 3-slice resizing is happening, feed scrollContentH the value from the start of the resize so they don't keep redrawing
          self.scrollContentH = resizeInitialYHs.scrollContentH or self.scrollContentH
        else setScrollYFromReaper(self) -- else follow Reaper's TCP scroll
        end
      end,
      onDpiChange = function(self)
        doPopulateTracks = true
        doArrange = true
      end
      }  
    trackContainer.children = nil

    
    getTcpBgCol() -- sets tcpBgCol from the Default_7.0 theme, if valid
    local maxPinnedTrackY = getMaxPinnedY() -- compensate for pinned tracks and their envs 
    local showHiddenTracks, showPinnedTracks = reaper.GetToggleCommandStateEx(0, 43574), 1-reaper.GetToggleCommandStateEx(0, 43573) 
    local absFDepth = 0 -- running total of the absolute folder depth
    local _, tcSpacerSizePref = reaper.get_config_var_string('trackgapmax')
    trackContainer.spacerSizePref = tonumber(tcSpacerSizePref) or 16 -- store that, it gets used in several h calculations
    trackContainer.stripByTrack = {} -- a table of pointers to each strip, but keyed by Reaper track pointer so it can be looked up cheaply
    trackContainer.folderStack = {}
    local insertTrackAt = trackContainer.folderStack -- floating pointer of where to stick the next track
    local parentStack = {} -- a (number of folder levels) deep stack of pointers to all the parentage of the track, expand/contract in response to I_FOLDERDEPTH
    
    trackContainer.onReaperChange = function(self)
      local folderSig = {}
      for i = 0, reaper.CountTracks(0) - 1 do -- make a big string of all the tracks and their FOLDERDEPTH values, to see if the structure or order has changed
        local track = reaper.GetTrack(0, i)
        folderSig[i+1] = tostring(track)..reaper.GetMediaTrackInfo_Value(track, 'I_FOLDERDEPTH') -- append this track to the big string
      end
      folderSig = table.concat(folderSig)
      if folderSigOld == nil then folderSigOld = folderSig
      elseif folderSig ~= folderSigOld then folderSigOld = folderSig; doPopulate = true end -- folder structure has changed, so doPopulate

      if dragCache.pendingHeightRestore and gfx.mouse_cap & 1 == 0 then -- mouse released; restore container to its true height
        local foundHeightEl = false
        for _,drawBlock in pairs(els) do
          for i, el in ipairs(drawBlock) do
            if el.trackProps and el.trackProps.track == dragCache.pendingHeightRestore.track and el.parent == self then
              el.scaledH = dragCache.pendingHeightRestore.h
              doArrange = true
              foundHeightEl = true; break
            end
          end
          if foundHeightEl then break end
        end
        dragCache.pendingHeightRestore = nil
      end
    end
    
    getDeferredFolderDepth = function(track)
      if dragCache.deferredFolderDepths and dragCache.deferredFolderDepths[track] ~= nil then return dragCache.deferredFolderDepths[track] -- a drag is ongoing, read from the deferred folder structure
      else return reaper.GetMediaTrackInfo_Value(track, 'I_FOLDERDEPTH') -- else get depth directly from Reaper
      end
    end
    
    setDeferredFolderDepth = function(track, value) 
      if deferDraggedFolderChanges == 1 then -- write depth to the deferred folder stucture, lets see where this ongoing drag ends up
        if not dragCache.deferredFolderDepths then dragCache.deferredFolderDepths = {} end
        dragCache.deferredFolderDepths[track] = value
      else reaper.SetMediaTrackInfo_Value(track, 'I_FOLDERDEPTH', value) -- else write depth directly to Reaper in real time
      end
    end

    local masterProps -- master needs props for its strip, but it isn't part of folderStack (below)
    if reaper.GetMasterTrackVisibility()&1~=0 then
      local master = reaper.GetMasterTrack(0)
      local tcp_h, thisYPadding = reaper.GetMediaTrackInfo_Value(master, "I_TCPH") * pixelScale, 2 * scaleMult
      if tcp_h > (29 * scaleMult) then thisYPadding = 3 * scaleMult end -- do the y-axis squeeze
      if tcp_h > (30 * scaleMult) then thisYPadding = 4 * scaleMult end
      local strip = El:trackStrip{ parent=trackContainer, track=master, trackIdx=-1, scaledYInnerPadding=thisYPadding, stripByTrack=trackContainer.stripByTrack }
      local _, masterName = reaper.GetTrackName(master)
      masterProps = {name=masterName, I_FOLDERDEPTH=0, B_TCPPIN=strip.B_TCPPIN, B_SHOWINTCP=1, fDepth=0, rawTrackY=getTrackYPos(master), scaledH=trackTotalH(master), tcp_h=tcp_h,
        yPadding=thisYPadding, track=master, trackIdx=-1, strip=strip, isMaster=true}
    end

    for i = 0, reaper.CountTracks(0) - 1 do
      local track = reaper.GetTrack(0, i)
      local tcp_y = getTrackYPos(track)
      local tcp_h = reaper.GetMediaTrackInfo_Value(track, "I_TCPH") * pixelScale
      local thisYPadding = 2 * scaleMult
      if tcp_h > (29 * scaleMult) then thisYPadding = 3 * scaleMult end -- do the y-axis squeeze
      if tcp_h > (30 * scaleMult) then thisYPadding = 4 * scaleMult end  
      local totalH = trackTotalH(track)
      local strip = El:trackStrip{ parent=trackContainer, track=track, trackIdx=i, scaledYInnerPadding=thisYPadding, stripByTrack=trackContainer.stripByTrack }
      local I_FOLDERDEPTH, I_SPACER = getDeferredFolderDepth(track), strip.I_SPACER -- read the cached values back off the strip
      local B_TCPPIN, B_SHOWINTCP = strip.B_TCPPIN, strip.B_SHOWINTCP

      local _, trackName = reaper.GetTrackName(track)
      local props = {name=trackName, I_FOLDERDEPTH=I_FOLDERDEPTH, B_TCPPIN=B_TCPPIN, B_SHOWINTCP=B_SHOWINTCP, fDepth=absFDepth, rawTrackY=tcp_y, scaledH=totalH, tcp_h=tcp_h,
        yPadding=thisYPadding,
        track=track, trackIdx=i}
      props.strip = strip -- store strip reference so the graphicalFolder container can use its already-computed arrY
      if #parentStack > 0 then props.folderParent = parentStack[#parentStack].folderProps end -- include the folder parent's props, if it has one one
      table.insert(insertTrackAt, props) -- insertTrackAt is a pointer to a location in folderStack
      
      if B_TCPPIN==0 or showPinnedTracks==0 then
        for _, thisParent in ipairs(parentStack) do  -- nesting : add this track's height to the height at every level of its parentage
          thisParent.folderProps.scaledH = thisParent.folderProps.scaledH + totalH + (I_SPACER*(trackContainer.spacerSizePref or 16)*pixelScale)

        end
      end
      
    -- prepare parentStack and insertTrackAt for the next track
      if I_FOLDERDEPTH == 1 then -- this track is a folder so next track will be its child  
        -- One day this folder will be closed, and we will want to restore insertTrackAt to what it was before the folder was made. 
        -- Also store a pointer to the folder's props, so its scaledH can be messed with when the nesting thing is done.
        table.insert(parentStack, {returnTo=insertTrackAt, folderProps=props}) 
        props.children = {}
        insertTrackAt = props.children
      elseif I_FOLDERDEPTH < 0 then -- this track was the end of one (or more) folder levels
        for d = 1, math.abs(I_FOLDERDEPTH) do -- increment sign-fixed value of I_FOLDERDEPTH as the number of folders that just ended
          if #parentStack > 0 then insertTrackAt = table.remove(parentStack).returnTo end
        end
      else -- else I_FOLDERDEPTH==0, next track will be the same as this one so change nothing
      end
      
      absFDepth = absFDepth + I_FOLDERDEPTH -- prepare absFDepth for the next track
    end
    
    local function walkFolderStack(t)
      for i, trackProps in ipairs(t) do
        if (trackProps.B_TCPPIN==0 or showPinnedTracks==0) and (trackProps.B_SHOWINTCP>0 or showHiddenTracks==1) then -- not actively pinned or hidden
          El:graphicalFolder{parent=trackContainer, trackProps=trackProps}
        end
        if trackProps.children then walkFolderStack(trackProps.children) end
      end
    end 
    if masterProps and (masterProps.B_TCPPIN==0 or showPinnedTracks==0) then El:graphicalFolder{parent=trackContainer, trackProps=masterProps} end
    walkFolderStack(trackContainer.folderStack)

    local function walkFolderStackPinned(t)
      for i, trackProps in ipairs(t) do
        if (trackProps.B_TCPPIN>0) and (trackProps.B_SHOWINTCP>0 or showHiddenTracks==1) then
          El:graphicalFolder{parent=pinnedTrackContainer, trackProps=trackProps}
        end
        if trackProps.children then walkFolderStackPinned(trackProps.children) end
      end
    end 
    
    drawBlockBoundsEls[drawBlockIndex.pinned] = nil -- clear pinned block's bounds element until needed
    if showPinnedTracks==1 then
      pinnedTrackContainer = El:rect{ parent=trackContainer, drawBlock=drawBlockIndex.pinned, screenY=0, ignoreScrollY=true, h=maxPinnedTrackY+10, r={toEdge, canvas, 'right', 1}, col=scriptBGcol,
        onArrange = function(self)
          drawBlockBoundsEls[drawBlockIndex.pinned] = self
          local newScaledH = (getMaxPinnedY() + 10) * scaleMult
          if newScaledH ~= self.scaledH then -- pinned area is being resized
            self.scaledH, self.arrH = newScaledH, newScaledH -- remember, onArrange funcitons happen at the end of standard Arrange, so its all in arranged and scaled values.

            dirtyZoneTheWholeBlock(self.drawBlock) 
            doArrange = true
          end
        end}
      if masterProps and masterProps.B_TCPPIN>0 then El:graphicalFolder{parent=pinnedTrackContainer, trackProps=masterProps} end
      walkFolderStackPinned(trackContainer.folderStack)
    end 

  
  elseif page == 'notes' then

    currentPageIsScrollBuffer = false -- project and item notes do their own scrollbar; track notes is indeed scrollBuffer and will change this to true below
    
    local chosenNoteType = noteTypes[noteType.value].title
    local thisYPadding = 2 
    if notesContainer then notesContainer:purge() end
    notesContainer = El:rect{drawBlock=drawBlockIndex.content, col=scriptBGcol, y=rulerHeight, r={toEdge, canvas, 'right', 1}, b={toEdge, canvas, 'bottom', 1}, interactive = false, excludeFromDirtyZone=true, children = nil,
      onArrange = function(self) drawBlockBoundsEls[drawBlockIndex.content] = self end }
    
    if vIsDev~=true and chosenNoteType=='track' then chosenNoteType='project' end -- remove all this when isDev is resolved
    notesContainer.isDevCheckedNoteType = chosenNoteType -- record what was actually populated, since chosenNoteType has been funked with

    if chosenNoteType ~= 'track' then -- then project or item notes
      notesContainer.isScrollbarParentY, notesContainer.scrollY = true, 0
      notesContainer.onArrange = function(self) drawBlockBoundsEls[drawBlockIndex.content] = self end -- I'm the bounds El
      notesContainer.innerBound = El:rect{parent=notesContainer, x=0, y=0, w=0, h=0, interactive=false, ignoreScrollY=true, ignoredByFlow=true,
        onArrange = function(self) self.arrW = math.max((self.parent.arrW or 0) - ((self.parent.scrollbarEl and self.parent.scrollbarEl.offStage == false) and 16*scaleMult or 0), 0) end}
    end

    local function fitNoteStripH(self, notes, widthTrim, extraH) -- measure the note text at the strip's width, and size the strip to fit it
      local availableWidth = ((self.parent.innerBound.arrW or self.parent.w)/scaleMult) - widthTrim
      local totalTextHeight = measureNoteHeight(notes, availableWidth, noteSizes[noteSize.value].style, noteSizes[noteSize.value].lineSpacing, noteSizes[noteSize.value].paragraphSpacing)
      self.h = totalTextHeight + extraH
      if self.h*scaleMult ~= self.scaledH then doArrange = true end
      self.arrH = self.h*scaleMult -- final scaled pixels
      self.scaledH = self.arrH --  so the next pass's scrollableH accumulation, which uses scaledH, sees it
    end

    if chosenNoteType == 'track' then
    
      currentPageIsScrollBuffer = true -- this page uses the "scrolling buffer plus pinned buffer" setup
      if notesContainer then notesContainer:purge(); notesContainer = nil end -- if you've switched here from a project or items notes, purge their container
      
      if trackContainer then trackContainer:purge() end -- if you've swithed here from a track
      trackContainer = El:rect{drawBlock=drawBlockIndex.content, y=rulerHeight or 0, col=scriptBGcol, r={toEdge, canvas, 'right', 1}, b={toEdge, canvas, 'bottom', 1}, interactive = false, excludeFromDirtyZone=true,
        isScrollbarParentY=true, scrollY=0,
        onArrange = function(self)
          drawBlockBoundsEls[drawBlockIndex.content] = self
          if self.stripByTrack then 
            local runningContentY = accumulateTrackContentYs(self) -- writes to each strip its contentY and centerY, then returns the total content height
            self.scrollContentH = math.max(runningContentY, gfx.h)
          end
          if activelyResizingH and resizeInitialYHs then -- 3-slice resizing: feed scrollContentH from the start of the resize so they don't keep redrawing
            self.scrollContentH = resizeInitialYHs.scrollContentH or self.scrollContentH
          else setScrollYFromReaper(self) -- else follow Reaper's TCP scroll
          end
        end,
        onDpiChange = function(self) doPopulate = true end
        }
      trackContainer.children = nil
      trackContainer.stripByTrack = {} -- a table of pointers to each strip, keyed by Reaper track pointer for cheap lookup
      local _, tcSpacerSizePref = reaper.get_config_var_string('trackgapmax')
      trackContainer.spacerSizePref = tonumber(tcSpacerSizePref) or 16 -- used in the content-Y height calculations

      local showPinnedTracks = 1-reaper.GetToggleCommandStateEx(0, 43573)
      local maxPinnedTrackY = getMaxPinnedY() -- compensate for pinned tracks and their envs
      drawBlockBoundsEls[drawBlockIndex.pinned] = nil -- clear pinned block's bounds element until needed
      if showPinnedTracks==1 then
        pinnedTrackContainer = El:rect{ parent=trackContainer, drawBlock=drawBlockIndex.pinned, screenY=0, ignoreScrollY=true, h=maxPinnedTrackY+10, r={toEdge, canvas, 'right', 1}, col=scriptBGcol,
          onArrange = function(self)
            drawBlockBoundsEls[drawBlockIndex.pinned] = self
            local newScaledH = (getMaxPinnedY() + 10) * scaleMult
            if newScaledH ~= self.scaledH then -- pinned area is being resized
              self.scaledH, self.arrH = newScaledH, newScaledH
              dirtyZoneTheWholeBlock(self.drawBlock)
              doArrange = true
            end
          end}
      end
    
      for i = trackNoteBuffer.lo, trackNoteBuffer.nextIdx - 1 do gfx.setimgdim(i, 0, 0) end -- clear any buffers used last time
      trackNoteBuffer.nextIdx = trackNoteBuffer.lo
      local function createTrackNoteStrip(track, trackIdx, isMaster)
      
        local tcp_h = reaper.GetMediaTrackInfo_Value(track, "I_TCPH") * pixelScale
        local B_TCPPIN = reaper.GetMediaTrackInfo_Value(track, "B_TCPPIN")
        local parent = (B_TCPPIN>0 and showPinnedTracks==1) and pinnedTrackContainer or trackContainer -- pinned tracks live in the fixed pinned buffer, the rest in the scrolling content buffer
        local thisCol = scriptBGcol
        local trackCol = not isMaster and getTrackCustomColor(track)
        if trackCol then thisCol = compositeCols(thisCol, trackCol, (customColStrength.value*0.01)) end
        local finalTextCol, finalBgCol = noteStyles[noteStyle.value].textCol, noteStyles[noteStyle.value].bgCol
        if notesColText==1 and trackCol then finalTextCol = trackCol end
        local useThisCol = noteStyles[noteStyle.value].bgCol=='useThisCol' -- Dark style: background is the track-colour tint
        if useThisCol then finalBgCol = thisCol end
        local bgTint = useThisCol and not isMaster -- master excluded from the track-colour tint (and its live update)

        local strip = El:trackStrip{ parent=parent, track=track, trackIdx=trackIdx, stripByTrack=trackContainer.stripByTrack,
          col=finalBgCol, trackColFill = bgTint, img=noteStyles[noteStyle.value].img, tile=noteStyles[noteStyle.value].tile }
        strip.x, strip.w = 0, 0 -- override El:trackStrip's 4px inset; track notes fill edge-to-edge
        
        local ret, notes = reaper.GetSetMediaTrackInfo_String(track, 'P_NOTES', '', false) 
        local thisYPadding = 2
        if tcp_h > (29 * scaleMult) then thisYPadding = 4 end -- do the y-axis squeeze
        if tcp_h > (30 * scaleMult) then thisYPadding = 6 end
        
        if vIsDev==true then
        
          local trackNoteEl = El:trackNoteText{ parent=strip, x=0, y=thisYPadding, w=6, h=-thisYPadding, r={toEdge, strip, 'right', 1}, b={toEdge, strip, 'bottom', 1},
            track=track, noteStr=notes, textStyle=noteSizes[noteSize.value].style, lineSpacing=noteSizes[noteSize.value].lineSpacing, paragraphSpacing=noteSizes[noteSize.value].paragraphSpacing,
            textCol=finalTextCol, bgCol=finalBgCol, bgImg=noteStyles[noteStyle.value].img, bgTile=noteStyles[noteStyle.value].tile, bgTint=bgTint,
            scrollBarBgCol=noteStyles[noteStyle.value].scrollBarBgCol, scrollBarImg=noteStyles[noteStyle.value].scrollBarImg }
          
          local trackNoteScrollbar = El:scrollbar{ parent=strip, scrollTarget=trackNoteEl, x=-16, w=10, minThumbH=16, wheelGearing=3,
            img=noteStyles[noteStyle.value].scrollBarImg, bgCol=noteStyles[noteStyle.value].scrollBarBgCol } -- the scrollbar when a note overflows
          trackNoteScrollbar.ignoreScrollY = false -- it lives in the scrolling content buffer, so it must follow the content scrollParentY (unlike a fixed page scrollbar)
          trackNoteEl.noteScrollbar = trackNoteScrollbar
          
          local barValueChange = trackNoteScrollbar.bar.onValueChange -- wrap the bar's onValueChange so an internal scroll also re-blits the note's visible slice
          trackNoteScrollbar.bar.onValueChange = function(self, dVal, isDrag) barValueChange(self, dVal, isDrag); trackNoteEl:addToDirtyZone() end
          trackNoteEl.mouseWheel = function(self, wheel_amt) if trackNoteScrollbar.bar and trackNoteScrollbar.offStage~=true then trackNoteScrollbar.bar:mouseWheel(wheel_amt) end end

        end
          
        
        local div = El:rect{parent=strip, x=-6, y=-1, h=1, r={toEdge, canvas, 'right', 1}, t={toEdge, strip, 'bottom', 1}, interactive=false, col=noteStyles[noteStyle.value].divCol or {0,0,0,75} }
      end
      
      if reaper.GetMasterTrackVisibility() & 1 ~= 0 then createTrackNoteStrip(reaper.GetMasterTrack(0), -1, true) end -- Add master track notes if visible
      for i = 0, reaper.CountTracks(0) - 1 do createTrackNoteStrip(reaper.GetTrack(0, i), i, false) end -- Add normal track notes
    
    
    elseif chosenNoteType == 'project' then 

      local getNotes = function()
        local _, title = reaper.GetSetProjectInfo_String(0, 'PROJECT_TITLE', '', false)
        local _, author = reaper.GetSetProjectInfo_String(0, 'PROJECT_AUTHOR', '', false)
        local projectNotes = reaper.GetSetProjectNotes(0, false, '')
        return 'Title: '..title..'\n'..'Author: '..author..'\n'..projectNotes 
      end
      local notes = getNotes()

      local strip = El:rect{ parent=notesContainer, x=0, y=0, w=0, h=0, col=noteStyles[noteStyle.value].bgCol,
        img=noteStyles[noteStyle.value].img, tile=noteStyles[noteStyle.value].tile, r={toEdge, canvas, 'right', 1}, xInnerPadding=6, ignoreParentClippedHidden=true,

        onArrange = function(self) fitNoteStripH(self, notes, 18 + 6/scaleMult, 18) end -- flow and then measure your text. Width trim: some fudgy numbers
        }
      
      local textBox = El:rect{ parent=strip, x=0, y=6, w=-6, h=0, r={toEdge, notesContainer.innerBound, 'right', 1}, b={toEdge, strip, 'bottom', 1}, 
        text={style=noteSizes[noteSize.value].style, lineSpacing=noteSizes[noteSize.value].lineSpacing, paragraphSpacing=noteSizes[noteSize.value].paragraphSpacing, 
        vCenter=false, align=0, str=notes, col=noteStyles[noteStyle.value].textCol, wrap=true},
        onReaperChange = function(self)
          notes = getNotes()
          if notes~=self.text.str then self.text.str = notes; doArrange = true end -- text has changed
        end,
        onFps = function(self) self:onReaperChange() end, myFps = 1, -- changing project notes text doesn't change chgidx, so check every 1sec 
        doubleClick = function(self) deferAction(40021) end -- defer to send command ID 40021 outside the runloop input handling, so focus can leave
        }
        
    
    else -- else item notes
    
      notesContainer.onReaperChange = function(self)
        local currentSelection = {}
        for i = 0, reaper.CountMediaItems(0) - 1 do
          local thisItem = reaper.GetMediaItem(0, i)
          if reaper.IsMediaItemSelected(thisItem) then table.insert(currentSelection, {thisItem, i}) end
        end
        
        if not self.savedSelection then self.savedSelection = currentSelection 
        else -- else compare the current selection to the saved one
          local selectionChanged = false
          if #currentSelection ~= #self.savedSelection then selectionChanged = true -- the count has changed, that'll do
          else -- count is the same, but are they the same items?
            for j, itemData in ipairs(currentSelection) do
              if itemData[1] ~= self.savedSelection[j][1] then 
                selectionChanged = true; break -- that's not the same item, that'll do
                
              else -- else check for the newly not empty
                local _, itemNotes = reaper.GetSetMediaItemInfo_String(itemData[1], 'P_NOTES', '', false)
                if itemNotes and itemNotes ~= '' then -- this item has notes, check we didn't previously think it was empty 
                  local foundInChildren = false
                  for _, k in ipairs(notesContainer.children) do if k.itemIdx and k.itemIdx==itemData[2] then foundInChildren = true end end
                  if not foundInChildren then doPopulate=true; break end -- none of children have that index, so its newly filled, so doPopulate. 
                end
              end
              
            end
          end 
          if selectionChanged then self.savedSelection, doPopulate = currentSelection, true end
        end
        
        for j, k in ipairs(notesContainer.children) do -- check for wrongness from text or col changes
          if k.itemIdx then -- if its got an itemIdx, its an item strip.
            if k.children[2] and k.children[2].text.str then -- child 2 is the text box
              local item = reaper.GetMediaItem(0, k.itemIdx)
              if not item then doPopulate = true -- there's supposed to be an item there, things have changed, repopulate
              else
                local _, currentItemNotes = reaper.GetSetMediaItemInfo_String(item, 'P_NOTES', '', false)
                if currentItemNotes ~= k.children[2].text.str then doPopulate = true end -- item text has changed, repopulate
                if notesColText == 1 then
                  local itemCustomCol = getItemCustomColor(item)
                  if RGBNotSame(itemCustomCol, k.children[2].text.col) then doPopulate = true end -- item col has changed, repopulate
                end
              end

            end
          end 
        end
      
      end 
      
      local function createItemNoteStrip(item, itemIdx, itemName, trackName, itemPos, itemNotes)
        
        local finalTextCol, finalBgCol = noteStyles[noteStyle.value].textCol, noteStyles[noteStyle.value].bgCol
        if noteStyles[noteStyle.value].bgCol=='useThisCol' then finalBgCol = scriptBGcol end
        local headerStr = trackName or itemName
        local titleH, posH = 20, 16
        if not headerStr then titleH = 0 end

        if notesColText == 1 then -- do text colouring
          local itemCustomCol = getItemCustomColor(item)
          if itemCustomCol then finalTextCol = itemCustomCol end
        end

        local strip = El:rect{ parent=notesContainer, itemIdx=itemIdx, flow=true, x=0, y=0, w=10000, h=0, col=finalBgCol, img=noteStyles[noteStyle.value].img, tile=noteStyles[noteStyle.value].tile,
           r={toEdge, canvas, 'right', 1}, itemNotes=itemNotes, ignoreParentClippedHidden=true, 
           onArrange = function(self) fitNoteStripH(self, self.itemNotes, 14 + 2/scaleMult, titleH + posH + 12) end -- width trim: more fudged numbers. +12 for a nice gap
          }
        
        local showItemProps = function(self) deferActionForOneItem(item, 40009) end

        El:rect{ parent=strip, x=0, y=0, w=0, h=titleH, r={toEdge, notesContainer.innerBound, 'right', 1}, -- notesContainer.innerBound is noteContainer minus the potentailly present scrollbar gutter
          knockoutText=true, text={style=noteSizes[noteSize.value].style, align=4, str=headerStr, col=finalTextCol, wrap=false}, toolTip='Item properties', doubleClick=showItemProps }

        local textBox = El:rect{ parent=strip, x=0, y=titleH+posH+2, w=0, h=0, r={toEdge, notesContainer.innerBound, 'right', 1}, b={toEdge, strip, 'bottom', 1},
          text={style=noteSizes[noteSize.value].style, lineSpacing=noteSizes[noteSize.value].lineSpacing, paragraphSpacing=noteSizes[noteSize.value].paragraphSpacing, 
          vCenter=false, align=0, str=itemNotes, col=finalTextCol, wrap=true}, col={0,0,0,0},
          doubleClick = function(self) deferActionForOneItem(item, 40850) end -- Item: Show notes for items
          }

        El:rect{ parent=strip, x=0, y=titleH, w=0, h=posH, r={toEdge, notesContainer.innerBound, 'right', 1}, knockoutText=true, text={style=1, align=4, str=itemPos, col=setAlpha(finalTextCol, 200), wrap=false}, toolTip='Item properties', doubleClick=showItemProps }
        --local div = El:rect{parent=strip, x=0, y=-1, h=1, r={toEdge, notesContainer.innerBound, 'right', 1}, t={toEdge, strip, 'bottom', 1}, interactive=false, col=setAlpha(finalTextCol,100) }
      end

      
      local itemsWithNotes, anItemIsSelected = {}, false -- build 'itemsWithNotes', a table of qualifying entries for making into itemNotes
      for i = 0, reaper.CountMediaItems(0) - 1 do
        local item = reaper.GetMediaItem(0, i)
        if reaper.IsMediaItemSelected(item) then
          anItemIsSelected = true
          local _, itemNotes = reaper.GetSetMediaItemInfo_String(item, 'P_NOTES', '', false)
          if itemNotes and itemNotes ~= '' then
            local take = reaper.GetActiveTake(item)
            local itemName, trackName
            if take then
              _, itemName = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
              if itemName == '' then itemName = 'Unnamed Item' end
            else _, trackName = reaper.GetTrackName(reaper.GetMediaItemTrack(item)) -- no item name so use the track name
            end
            local itemPos = reaper.format_timestr_pos(reaper.GetMediaItemInfo_Value(item, 'D_POSITION'), '', -1) -- time formatting mode overrides: -1=proj default.
            table.insert(itemsWithNotes, {item = item, idx = i, itemName = itemName, trackName = trackName, itemPos = itemPos, itemNotes = itemNotes})
          end
        end
      end
      
      if #itemsWithNotes > 0 then
        for i, itemData in ipairs(itemsWithNotes) do
          createItemNoteStrip(itemData.item, itemData.idx, itemData.itemName, itemData.trackName, itemData.itemPos, itemData.itemNotes)
        end
      else -- nothing to show
        local msgString = 'No media items selected'
        if anItemIsSelected==true then  msgString = 'No item notes on the selected item(s)' end
        local emptyMsg = El:rect{ parent=notesContainer, x=0, y=0, w=0, h=36, r={toEdge, notesContainer, 'right', 1}, text={style=2, align=5, str=msgString, col={160,160,160}, wrap=false}, interactive=false,}
        if anItemIsSelected==true then
          El:button{parent=notesContainer, x=-15, y=36, w=30, h=30, l={toEdge, notesContainer, 'right', 0.5}, img='toolbar_add_insert', 
            onMouseDown = function(self)
              local selectedItems = notesContainer.savedSelection or {}
              local selectedCount = #selectedItems
              local retval, user_input = reaper.GetUserInputs( 'Add placeholder notes to '..selectedCount..' item'..(selectedCount==1 and '' or 's'), 1, 'Placeholder text:,-', '-')
              if retval then
                reaper.Undo_BeginBlock()
                for _, itemData in ipairs(selectedItems) do reaper.GetSetMediaItemInfo_String(itemData[1], 'P_NOTES', user_input, true) end
                reaper.Undo_EndBlock('Add placeholder item notes to selected media items', -1)
                doPopulate = true
              end
            end
          }
        end
      end
      
    end

    if chosenNoteType ~= 'track' then 
      notesContainer.scrollbarEl = El:scrollbar{parent=notesContainer, x=-10, y=0, w=10, minThumbH=16, wheelGearing=10, drawBlock=drawBlockIndex.scrollbar, boundElCandidate=true, img=noteStyles[noteStyle.value].scrollBarImg,
        bgCol=noteStyles[noteStyle.value].scrollBarBgCol}
      notesContainer.mouseWheel = function(self, wheel_amt)
        if self.scrollbarEl and self.scrollbarEl.bar then self.scrollbarEl.bar:mouseWheel(wheel_amt) end -- mousewheel do the scrollbar
      end
    end
    
    
    
  
  elseif page == 'paint' then
  
    local gradW = 24 -- the gradient column width
    currentPageIsScrollBuffer = true -- this page uses the "scrolling buffer plus pinned buffer" setup
    userPaletteCols = userPaletteCols or {} -- the colours picked into the User Palette. Global so it outlives populate
    eyedropper = eyedropper or {} -- Global to outlive populate
    paintBoxTrackFilter = paintBoxTrackFilter or {value=nil} -- nil, 'odd' or 'even': narrows the selected tracks to odd or even track numbers. Global to outlive populate

    function eyedropper.arm(onPicked)
      eyedropper.armed, eyedropper.onPicked = true, onPicked
      cursorOverride = function(el)
        if el and el.pickableCol then return curEyedropperFilled end
        return curEyedropper
      end
      applyCursor()
      addClickWatch('eyedropper', function(hit) if not (hit and hit.pickableCol) then eyedropper.cancel() end end) -- click away cancels the eyedropper
    end

    function eyedropper.cancel()
      eyedropper.armed, eyedropper.onPicked, cursorOverride = nil, nil, nil
      applyCursor()
      removeClickWatch('eyedropper')
    end

    function eyedropper.pick(col)
      local onPicked = eyedropper.onPicked -- hold on to it, cancel is about to clear it
      eyedropper.cancel()
      if onPicked then
        onPicked({col[1], col[2], col[3]}) -- a copy, not a reference to the swatch's own col
        if gfx.mouse_cap&8 == 8 then eyedropper.arm(onPicked) end -- shift is down, stay armed for more
      end
    end

    if notesContainer then notesContainer:purge(); notesContainer = nil end -- if you've switched here from a project or items notes, purge their container
    if trackContainer then trackContainer:purge() end -- if you've switched here from a track page

    trackContainer = El:rect{drawBlock=drawBlockIndex.content, y=rulerHeight or 0, col=scriptBGcol, r={toEdge, canvas, 'right', 1}, b={toEdge, canvas, 'bottom', 1}, interactive = false,
      excludeFromDirtyZone=true, isScrollbarParentY=true, scrollY=0,
      onArrange = function(self)
        drawBlockBoundsEls[drawBlockIndex.content] = self
        if self.stripByTrack then
          local runningContentY = accumulateTrackContentYs(self) -- writes to each strip its contentY and centerY, then returns the total content height
          self.scrollContentH = math.max(runningContentY, gfx.h)
        end
        if activelyResizingH and resizeInitialYHs then -- 3-slice resizing: feed scrollContentH from the start of the resize so they don't keep redrawing
          self.scrollContentH = resizeInitialYHs.scrollContentH or self.scrollContentH
        else setScrollYFromReaper(self) -- else follow Reaper's TCP scroll
        end
      end,
      onDpiChange = function(self) doPopulate = true end
      }
      
    trackContainer.children = nil
    trackContainer.stripByTrack = {} -- a table of pointers to each strip, keyed by Reaper track pointer for cheap lookup
    local _, tcSpacerSizePref = reaper.get_config_var_string('trackgapmax')
    trackContainer.spacerSizePref = tonumber(tcSpacerSizePref) or 16 -- used in the content-Y height calculations
    
    local showPinnedTracks = 1-reaper.GetToggleCommandStateEx(0, 43573)
    local maxPinnedTrackY = getMaxPinnedY() -- compensate for pinned tracks and their envs
    drawBlockBoundsEls[drawBlockIndex.pinned] = nil -- clear pinned block's bounds element until needed
    if showPinnedTracks==1 then
      pinnedTrackContainer = El:rect{ parent=trackContainer, drawBlock=drawBlockIndex.pinned, screenY=0, ignoreScrollY=true, h=maxPinnedTrackY+10, r={toEdge, canvas, 'right', 1}, col=scriptBGcol,
        onArrange = function(self)
          drawBlockBoundsEls[drawBlockIndex.pinned] = self
          local newScaledH = (getMaxPinnedY() + 10) * scaleMult
          if newScaledH ~= self.scaledH then -- pinned area is being resized
            self.scaledH, self.arrH = newScaledH, newScaledH
            dirtyZoneTheWholeBlock(self.drawBlock)
            doArrange = true
          end
        end}
    end
    
    trackContainer.onReaperChange = function(self) -- also runs on init
      
      if trackContainer.gradPanel then trackContainer.gradPanel:purge() end
      local selectedTracks = {}
      for i = 0, reaper.CountSelectedTracks(0) - 1 do table.insert(selectedTracks, reaper.GetSelectedTrack(0, i)) end
      
      if showGradientColumn==1 and #selectedTracks > 2 then -- if there's not at least three tracks then what's the point?
        local colStart, colEnd = reaper.GetTrackColor(selectedTracks[1]), reaper.GetTrackColor(selectedTracks[#selectedTracks])
        if colStart~=0 and colEnd~=0 then -- start and end both have a custom col
          --msg('trackContainer.onReaperChange '..#selectedTracks..' selectedTracks')
          if trackContainer.selectedTracksCntOld==nil or trackContainer.selectedTracksCntOld~=#selectedTracks 
            or trackContainer.colStartOld==nil or trackContainer.colEndOld==nil or colStart~=trackContainer.colStartOld or colEnd~=trackContainer.colEndOld then 
            if trackContainer.gradPanel then trackContainer.gradPanel:purge() end -- kill the old one 
            local r1, g1, b1 = reaper.ColorFromNative(colStart)
            local r2, g2, b2 = reaper.ColorFromNative(colEnd)
            local gradient = makeGradient({r1,g1,b1}, {r2,g2,b2}, #selectedTracks) -- returns gradient, a table of cols split into steps
            
            local gradBorder = 1
            trackContainer.gradPanel = El:rect{parent=trackContainer, x=-54, y=0, w=gradW, h=0, l={toEdge, canvas, 'right', 1}, col={255,0,0,0}, interactive=false, ignoreParentClippedHidden=true }  
            trackContainer.gradPanel.gradSelectedTracks, trackContainer.gradPanel.gradSegments = selectedTracks, {}
            trackContainer.gradPanel.onArrange = function(self)
              if not (self.gradSelectedTracks and #self.gradSelectedTracks>=2) then return end -- if there's not at least three tracks then what's the point?
              local gradWs, gradBorderS = gradW*scaleMult, gradBorder*scaleMult
              local firstC, lastC = trackContentCenterY(self.gradSelectedTracks[1]), trackContentCenterY(self.gradSelectedTracks[#self.gradSelectedTracks]) -- gett he up to date track centers
              self.scaledY, self.scaledH = firstC-(gradWs/2), (lastC-firstC)+gradWs
              self.arrY, self.arrH = (self.parent.arrY or 0) + self.scaledY, self.scaledH
              if self.surround then self.surround.scaledY, self.surround.scaledH = 0, self.scaledH end
              if self.endCircle then self.endCircle.scaledY = (lastC - firstC) + gradBorderS end
              for _, seg in ipairs(self.gradSegments) do
                local a, b = trackContentCenterY(seg.a), trackContentCenterY(seg.b)
                seg.el.scaledY, seg.el.scaledH = (a-firstC) + gradBorderS + (gradWs/2), b-a
              end
            end
            
            local sCol, sColMouseOver = {50,50,50,255}, {255,255,255,255}
            trackContainer.gradPanel.surround = El:primitive{parent=trackContainer.gradPanel, x=0, y=0, w=gradW, h=0, shape='capsule', col=sCol, -- h is a placeholder; onArrange sets scaledH
              mouseOver = function(self)
                if self.col == sCol then self.col = sColMouseOver; self:addToDirtyZone() end
              end,
              mouseAway = function(self)
                if self.col == sColMouseOver then self.col = sCol; self:addToDirtyZone() end
              end,
              onMouseDown = function(self)
                reaper.Undo_BeginBlock()
                for i, track in ipairs(selectedTracks) do reaper.SetTrackColor(track, reaper.ColorToNative(gradient[i][1], gradient[i][2], gradient[i][3])) end
                reaper.Undo_EndBlock('Gradient between two custom colored tracks', -1)
                doPopulate = true
              end
            }
            
            El:circle{parent=trackContainer.gradPanel, x=gradBorder, y=gradBorder, w=gradW-(2*gradBorder), h=gradW-(2*gradBorder), col={r1, g1, b1}, interactive=false}
            trackContainer.gradPanel.endCircle = El:circle{parent=trackContainer.gradPanel, x=gradBorder, y=0, w=gradW-(2*gradBorder), h=gradW-(2*gradBorder), col={r2, g2, b2}, interactive=false}
            for i = 1, #selectedTracks-1 do -- gradRect all the gaps betwen the centerYs of the selectedTracks
              trackContainer.gradPanel.gradSegments[i] = {a=selectedTracks[i], b=selectedTracks[i+1], el = El:rect{parent=trackContainer.gradPanel, x=gradBorder, y=0, w=gradW-(2*gradBorder), h=0, interactive=false,
                col={gradient[i][1], gradient[i][2], gradient[i][3],255}, colB={gradient[i+1][1], gradient[i+1][2], gradient[i+1][3],255} } }
            end
            trackContainer.selectedTracksCntOld, trackContainer.colStartOld, trackContainer.colEndOld = #selectedTracks, colStart, colEnd
            
          end
        end
      else if trackContainer.gradPanel then trackContainer.gradPanel:purge(); trackContainer.selectedTracksCntOld=nil end -- get rid of all that
      end
      
      
    end
    
    local function selectTrackCohort(track) -- returns this track's co-selected cohort, or makes it the sole selected track if it isn't selected.
      if reaper.IsTrackSelected(track) ~= true then reaper.SetOnlyTrackSelected(track) end
      local tracks = {};  for i = 0, reaper.CountSelectedTracks(0)-1 do tracks[#tracks+1] = reaper.GetSelectedTrack(0, i) end
      if #tracks == 0 then tracks[1] = track end -- its just me
      return tracks
    end

    local function makePaintBoxStrip(track, trackIdx)
      local B_TCPPIN = reaper.GetMediaTrackInfo_Value(track, "B_TCPPIN")
      local parent = (B_TCPPIN>0 and showPinnedTracks==1) and pinnedTrackContainer or trackContainer -- pinned tracks live in the fixed pinned buffer, the rest in the scrolling content buffer
      local mainCol, c = nil, reaper.GetTrackColor(track) -- fetch the track custom col, without using getTrackCustomColor (because that alters it to meet the minCustomColLum preference)
      getTcpBgCol() -- sets tcpBgCol from the Default_7.0 theme, if valid
      if (tcpBgCol~=nil and foldersPrefs.fpUseThemeBgCol==1) then mainCol = tcpBgCol -- is Default_7.0 and preference is on; use that
      else mainCol = foldersPrefs.fpBgCol -- use the preference color
      end  
    
      if c ~= 0 then local r,g,b = reaper.ColorFromNative(c);  mainCol = {r,g,b} end
      local strip = El:trackStrip{ parent=parent, track=track, trackIdx=trackIdx, stripByTrack=trackContainer.stripByTrack,
        col=scriptBGcol, trackColFill=false}
      
      if trackIdx ~= -1 then -- no colBox on the master
        El:primitive{parent=strip, x=-33, y=-11, h=22, w=26, shape='roundRect', shapeRounding=4, l={toEdge, canvas, 'right', 1}, t={toEdge, strip, 'parentBottom', 0.5}, col={30,30,30}, interactive=false}
        strip.colBox = El:primitive{parent=strip, x=-32, y=-10, h=20, w=24, shape='roundRect', shapeRounding=4, l={toEdge, canvas, 'right', 1}, t={toEdge, strip, 'parentBottom', 0.5}, col=mainCol, pickableCol = c~=0,
          onReaperChange = function(self) -- check if the colour has changed. Remember its the *RAW*, like mainCol, not the preferenced lum adjusted one
            local newCol, tc = mainCol, reaper.GetTrackColor(track)
            if tc ~= 0 then
              local r,g,b = reaper.ColorFromNative(tc); newCol = {r,g,b}; self.pickableCol = true
            else self.pickableCol = false -- if the eyedropper comes this way tell it to go away
            end
            if RGBNotSame(self.col, newCol) then self.col = newCol; self:addToDirtyZone() end
          end,
          onMouseDown = function(self)
            if eyedropper.armed then eyedropper.pick(self.col); return end -- don't open the colour picker, the eyedropper is armed and wants our col
            chooseCol(self.pickableCol and self.col or nil,
              function(col) -- the onOK function
                if reaper.ValidatePtr2(0, track, 'MediaTrack*')~=true then return end
                reaper.Undo_BeginBlock()
                for _, t in ipairs(selectTrackCohort(track)) do reaper.SetTrackColor(t, col) end
                reaper.Undo_EndBlock('Set track custom color', 1)
                reaper.ThemeLayout_RefreshAll(); reaper.UpdateArrange()
                doPopulate = true -- the palette itself may have gained or lost a colour
                end)
          end,
          onMouseDownRight = function(self)
            reaper.Undo_BeginBlock()
            for _, t in ipairs(selectTrackCohort(track)) do reaper.SetMediaTrackInfo_Value(t, "I_CUSTOMCOLOR", 0) end
            reaper.Undo_EndBlock('Remove track custom color', 1)
            reaper.ThemeLayout_RefreshAll(); reaper.UpdateArrange()
            doPopulate = true
          end
          }
      end

      strip.selDotRing = El:circle{parent=strip, x=-36, y=-4, h=8, w=8, l={toEdge, canvas, 'right', 1}, t={toEdge, strip, 'parentBottom', 0.5}, col=scriptBGcol }
      strip.SelDot = El:circle{parent=strip, x=-35, y=-3, h=6, w=6, l={toEdge, canvas, 'right', 1}, t={toEdge, strip, 'parentBottom', 0.5}, 
        onReaperChange = function(self)
          local newCol = scriptBGcol
          if reaper.IsTrackSelected(track)==true then newCol = {255,255,255} end
          if RGBNotSame(self.col, newCol) then self.col = newCol; self:addToDirtyZone() end
        end
        }
      
    end
    
    function palettesFromFile(path) -- returns an ordered table of all the palettes in this file
      local filePalettes, file = {}, io.open(path, 'r')
      if not file then return filePalettes end
      local contents = file:read('a')
      file:close()
      for name, body in contents:gmatch('([^\r\n=]+)=%s*(%b{})') do -- lol regex
        local cols = strToCols(body)
        if #cols > 0 then filePalettes[#filePalettes+1] = {name = name:match('^%s*(.-)%s*$'), cols = cols} end -- trimmed name, ignoring any line without colours
      end
      return filePalettes
    end

    function loadPalettes() -- load from all palettes_*.txt files in the images folder.
      local dir, fileNames, i, allPalettes = slashFix(script_path..'/WT_GraphicalAnnex_Images'), {}, 0, {}
      local fileName = reaper.EnumerateFiles(dir, i)
      while fileName do -- fill fileNames with the ...er... file names
        if fileName:match('^palettes_.*%.txt$') then fileNames[#fileNames+1] = fileName end
        i = i + 1
        fileName = reaper.EnumerateFiles(dir, i)
      end
      
      for _, fileName in ipairs(fileNames) do -- read each file and append its content to a single table of all the palettes, then return that
        local path = slashFix(script_path..'/WT_GraphicalAnnex_Images/'..fileName)
        for _, palette in ipairs(palettesFromFile(path)) do allPalettes[#allPalettes+1] = palette end
      end
      return allPalettes
    end

    function addRandPalette(pal, curpal)
      -- when applying to a project, there may be more discretetely coloured tracks than colours in the palette, so make new slightly different colours to maintain the difference
      local pass = math.floor(#pal/#curpal)
      local offs, adj, wadj = #pal, math.floor((pass+2)/3), 1 + (pass%3)
      for i = 1, #curpal do
        local a = { table.unpack(curpal[i]) }
        if a[wadj] > 128 then a[wadj] = math.max(a[wadj] - adj,0) else a[wadj] = math.min(a[wadj] + adj,255) end
        pal[#pal+1] = a
      end
      for i = #curpal, 2, -1 do
        local j = math.random(i)+offs
        pal[offs+i], pal[j] = pal[j], pal[offs+i]
      end
    end
    
    if reaper.GetMasterTrackVisibility() & 1 ~= 0 then makePaintBoxStrip(reaper.GetMasterTrack(0), -1) end -- master strip if visible
    for i = 0, reaper.CountTracks(0) - 1 do makePaintBoxStrip(reaper.GetTrack(0, i), i) end -- a strip per track
    
    local textCol, divCol = {180,180,180}, {80,80,80}
    local paintPanelW = -60
    if showGradientColumn==0 then paintPanelW = paintPanelW + gradW end
    paintPanel = El:rect{parent=canvas, drawBlock=drawBlockIndex.paintPanel, x=0, y=rulerHeight or 0, w=paintPanelW, h=0, r={toEdge, canvas, 'right', 1}, minW=120, b={toEdge, canvas, 'bottom', 1},
      col=scriptBGcol, interactive=true, excludeFromDirtyZone=true, innerPadding=6, isScrollbarParentY=true, scrollY=0,
      onArrange = function(self) drawBlockBoundsEls[drawBlockIndex.paintPanel] = self end}

    paintPanel.bgFill = El:rect{parent=paintPanel, x=-6, y=-6, w=0, h=0, r={toEdge, paintPanel, 'right', 1}, col=scriptBGcol, interactive=false, ignoredByFlow=true, 
      ignoreParentClippedHidden=true, ignoreScrollY=true,
      onArrange = function(self) self.arrH = self.parent.scrollContentH or self.parent.arrH or 0; self.scaledH = self.arrH end} 

    local panelScrollbar 
    local function wheelToPanelScrollbar(self, wheel_amt)
      if panelScrollbar and panelScrollbar.bar then panelScrollbar.bar:mouseWheel(wheel_amt) end
    end

    El:rect{parent=paintPanel, flow=true, r={toEdge, paintPanel, 'right', 1}, y=6, w=1, minW=60, h=20, text={style=3, align=4, str='Project Colors', col=textCol, wrap=true},
      col={255,100,40,0}, col=scriptBGcol, interactive=false}
    projectPalette = El:rect{parent=paintPanel, x=0, y=0, flow=true, w=0, h=0, r={toEdge, paintPanel, 'right', 1},  col={0,0,255,0}, innerPadding=2}
    
    local projectCols = getUniqueCustomCols()
    local selectionCols, selectionPalette = {}, nil
    local hsbOffset = {h=0, s=0, bright=0} -- cache during drag, apply on release
    local hsbDragPx = 200 -- drag distance for full deflection

    local function offsetCol(col)
      local h, s, bright = RGBtoHSB(col[1], col[2], col[3])
      return {HSBtoRGB(h + hsbOffset.h, math.Clamp(s + hsbOffset.s, 0, 1), math.Clamp(bright + hsbOffset.bright, 0, 1))}
    end

    local function previewHsbOffset() -- preview by continuously redoing the palette swatches
      local palette, cols = projectPalette, projectCols
      if wheelsTarget == 1 then palette, cols = selectionPalette, selectionCols end -- Selection Colors mode
      for i, swatch in ipairs(palette and palette.children or {}) do
        if cols[i] then swatch.col = offsetCol(cols[i]); swatch:addToDirtyZone() end
      end
    end

    local targetTypes = {'tracks', 'items', 'markers'}
    local function getTargetStrings(targetType)
      targetType = targetType or paintBoxTargetType.value
      if targetType=='markers' then return 'Markers & Regions', 'marker/region custom color'
      elseif targetType=='items' then return 'Items', 'item custom color'
      else return 'Tracks', 'track custom color' -- else tracks
      end
    end

    local function getTargetCount(target, targetType) -- how many selected
      target, targetType = target or selectionTarget(), targetType or paintBoxTargetType.value
      if targetType=='markers' then return #target.regionsMarkers
      elseif targetType=='items' then return target.items
      else return target.tracks -- else tracks
      end
    end

    local function targetObjects(target) -- the objects of the Selection to Color target, in order
      target = target or selectionTarget()
      if paintBoxTargetType.value == 'markers' then return target.regionsMarkers
      elseif paintBoxTargetType.value == 'items' then
        local items = {}; for i = 0, reaper.CountSelectedMediaItems(0)-1 do items[#items+1] = reaper.GetSelectedMediaItem(0, i) end
        return items
      else return target.trackList -- else tracks
      end
    end

    local function getCustomCol(obj) -- I_CUSTOMCOLOR (native|customColFlag, 0 = none) of a target object
      if paintBoxTargetType.value == 'markers' then return math.floor(reaper.GetRegionOrMarkerInfo_Value(0, obj, 'I_CUSTOMCOLOR'))
      elseif paintBoxTargetType.value == 'items' then return math.floor(reaper.GetMediaItemInfo_Value(obj, 'I_CUSTOMCOLOR'))
      else return math.floor(reaper.GetMediaTrackInfo_Value(obj, 'I_CUSTOMCOLOR')) -- else tracks
      end
    end

    local function setCustomCol(obj, v)
      if paintBoxTargetType.value == 'markers' then reaper.SetRegionOrMarkerInfo_Value(0, obj, 'I_CUSTOMCOLOR', v)
      elseif paintBoxTargetType.value == 'items' then reaper.SetMediaItemInfo_Value(obj, 'I_CUSTOMCOLOR', v)
      else reaper.SetMediaTrackInfo_Value(obj, 'I_CUSTOMCOLOR', v) -- else tracks
      end
    end

    local function getSelectionCols(target)
      local cols, seen, sig = {}, {}, {}
      for _, obj in ipairs(targetObjects(target)) do
        local c = getCustomCol(obj)
        if c & customColFlag ~= 0 and not seen[c] then
          seen[c] = true; sig[#sig+1] = c
          cols[#cols+1] = {reaper.ColorFromNative(c & customColMask)}
        end
      end
      return cols, table.concat(sig, ',')
    end

    local noCol = {}
    local function applyColToSelection(col, palCols)
      local target, n = selectionTarget(), nil
      local titleStr, undoNoun = getTargetStrings()
      local clearing = col == noCol
      n = getTargetCount(target)
      if n == 0 then reaper.ShowMessageBox('No '..titleStr:lower()..' are selected.', 'Nothing to color', 0); return end
      local randpal = {}
      local function nativeCol(i) -- needs making native ebcause getUniqueCustomCols keeps things OS colour for easier comparisons
        if palCols and i > #randpal then addRandPalette(randpal, palCols) end -- run out of palette, invent new slightly different colours
        local c = palCols and randpal[i] or col
        return reaper.ColorToNative(c[1], c[2], c[3])
      end

      reaper.Undo_BeginBlock()
      for i, obj in ipairs(targetObjects(target)) do setCustomCol(obj, clearing and 0 or nativeCol(i)|customColFlag) end
      if paintBoxTargetType.value=='markers' then reaper.UpdateTimeline() end -- Redraw the arrange view and ruler
      reaper.Undo_EndBlock((clearing and 'Clear ' or 'Set ')..undoNoun, -1)
      reaper.ThemeLayout_RefreshAll(); reaper.UpdateArrange()
      doPopulate = true -- the palette itself may have gained or lost a colour
    end

    swatchSizes = {{name='XS', w=18, h=12}, {name='S', w=24, h=16}, {name='M', w=30, h=20}, {name='L', w=36, h=24}, {name='XL', w=42, h=28}}
    swatchSize.value = math.Clamp(swatchSize.value, 1, #swatchSizes) -- a saved index from an older, longer table would index off the end
    local swatchDims = swatchSizes[swatchSize.value]
    local function makeSwatches(container, cols, removable) -- fill the swatches. removable=true lets a rightClick delete a swatch
      local lastSwatch
      for i, col in ipairs(cols) do
        lastSwatch = El:primitive{parent=container, shape='roundRect', shapeRounding=4, flow=true, w=swatchDims.w, h=swatchDims.h, col=col, mouseOverCursor = curEyedropperFilled, pickableCol=true,
          onMouseOver = function(self)
            if not self.hovered then -- -- track hovered has already happened to avoid spamming redraws
              self.hovered = true
              targetReadout:refresh() -- a removed marker selection doesn't increment chgIdx, so refresh for wrongness here
              self.mouseOverCursor = (getTargetCount(targetReadout.target) == 0) and curArrow or curEyedropperFilled
            end
          end,
          onMouseAway = function(self) self.hovered = nil end,
          mouseWheel = wheelToPanelScrollbar,
          onMouseDown = function(self)
            if eyedropper.armed then eyedropper.pick(self.col) else applyColToSelection(self.col) end
          end,
          onMouseDownRight = removable and function(self) table.remove(cols, i); doPopulate = true end or nil }
      end
      if lastSwatch then lastSwatch.onArrange = function(self) fitParentToFlow(self) end end -- the last swatch sizes the container to enclose the whole flow
    end

    makeSwatches(projectPalette, projectCols)

    local function makeHSBwheels()
      local hsb = El:rect{parent=paintPanel, y=4, flow=true, h=138, w=92, interactive=false, col={100,100,150,0} }
      hueDrag = El:dragWheel{parent=hsb, x=0, y=0, h=120, w=24, inset=2, flow=true, onDrag = function(dX, dY, self) hsbOffset.h = -dY * 360/hsbDragPx; previewHsbOffset() end }
      satDrag = El:dragWheel{parent=hsb, x=6, y=0, h=120, w=24, inset=2, flow=true, onDrag = function(dX, dY, self) hsbOffset.s = -dY/hsbDragPx; previewHsbOffset() end }
      briDrag = El:dragWheel{parent=hsb, x=6, y=0, h=120, w=24, inset=2, flow=true, onDrag = function(dX, dY, self) hsbOffset.bright = -dY/hsbDragPx; previewHsbOffset() end }
      local lineBreak = El:rect{parent=hsb, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, hsb, 'right', 1},  interactive=false, col={0,200,0,0} }

      El:rect{parent=hsb, flow=true, x=-6, y=6, w=36, h=12, col={0,255,0,0}, text={str='Hue', style=1, align=1, wrap=true, col=textCol} }
      El:rect{parent=hsb, flow=true, x=-6, y=0, w=36, h=12, col={100,255,180,0}, text={str='Sat', style=1, align=1, wrap=true, col=textCol} }
      El:rect{parent=hsb, flow=true, x=-8, y=0, w=40, h=12, col={180,0,255,0}, text={str='Bright', style=1, align=1, wrap=true, col=textCol} }

      --local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,200,0,0} }

      local wheelSwitch = El:rect{parent=paintPanel, flow=true, h=48, w=100, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,200,100,0} }
      El:rect{parent=wheelSwitch, x=0, y=0, r={toEdge, wheelSwitch, 'right', 1}, h=20, flow=true, interactive=false, col={100,100,40,0},
        text={style=2, align=4, lineSpacing=14, wrap=true, str='Wheels adjust:', col=textCol} }
      El:toggleValueButton{parent=wheelSwitch, flow=true, w=14, h=28, img='switch_thin_ud',
        getValue = function(self) return wheelsTarget end,
        onToggle = function(self, currentValue) wheelsTarget = 1-currentValue; doPopulate = true end -- do a whole repopulate so the wheels etc can move
      }
      El:rect{parent=wheelSwitch, x=0, y=0, w=94, h=28, flow=true, interactive=false, col={0,100,40,0},
        text={style=1, align=4, lineSpacing=14, wrap=true, str='All Project Colors \n Selection Colors', col=textCol} }

      --local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,200,0,0} }

      local function bakeHsbOffset(self) -- the drag is over: shift every custom colour in the project by it
        if hsbOffset.h==0 and hsbOffset.s==0 and hsbOffset.bright==0 then return end -- no drag
        local function offsetNativeCol(nativeCol)
          local newCol = offsetCol({reaper.ColorFromNative(nativeCol)})
          return reaper.ColorToNative(newCol[1], newCol[2], newCol[3])
        end
        local function offsetCustomColOnly(nativeCol)
          if nativeCol & customColFlag == 0 then return nil end
          return offsetNativeCol(nativeCol & customColMask) | customColFlag -- silly ai guff, I'm too sexy to care
        end
        reaper.Undo_BeginBlock()
        if wheelsTarget == 1 then -- Selection Colors mode
          for _, obj in ipairs(targetObjects()) do
            local newCol = offsetCustomColOnly(getCustomCol(obj))
            if newCol then setCustomCol(obj, newCol) end
          end
        else
          for i = 0, reaper.CountTracks(0)-1 do
            local track = reaper.GetTrack(0, i)
            local trackCol = reaper.GetTrackColor(track)
            if trackCol ~= 0 then reaper.SetTrackColor(track, offsetNativeCol(trackCol)) end
            for j = 0, reaper.CountTrackMediaItems(track)-1 do
              local item = reaper.GetTrackMediaItem(track, j)
              local newCol = offsetCustomColOnly(math.floor(reaper.GetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR')))
              if newCol then reaper.SetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR', newCol) end
            end
          end
          for i = 0, reaper.GetNumRegionsOrMarkers(0) - 1 do
            local rm = reaper.GetRegionOrMarker(0, i, '')
            local newCol = offsetCustomColOnly(math.floor(reaper.GetRegionOrMarkerInfo_Value(0, rm, 'I_CUSTOMCOLOR')))
            if newCol then reaper.SetRegionOrMarkerInfo_Value(0, rm, 'I_CUSTOMCOLOR', newCol) end
          end
        end

        reaper.Undo_EndBlock(wheelsTarget == 1 and 'Offset '..select(2, getTargetStrings())..'s' or 'Offset project custom colors', -1)
        reaper.ThemeLayout_RefreshAll(); reaper.UpdateTimeline() -- Redraw the arrange view and ruler
        hsbOffset.h, hsbOffset.s, hsbOffset.bright = 0, 0, 0
        doPopulate = true
      end

      for _, dragEl in ipairs({hueDrag, satDrag, briDrag}) do
        dragEl.mouseUp = bakeHsbOffset -- mouseUp ia a release inside the box, mouseAway is a release outside it
        dragEl.mouseAway = appendToFunc(dragEl.mouseAway, bakeHsbOffset)
      end
    end
    
    if wheelsTarget == 0 then makeHSBwheels() end
    div = El:rect{parent=paintPanel, x=0, y=6, h=1, w=-6, flow=true,  r={toEdge, paintPanel, 'right', 1}, interactive=false, col=divCol }
    
    
  
    
    function selectionTarget()
      local t = {regionsMarkers={}}
      for i = 0, reaper.GetNumRegionsOrMarkers(0) - 1 do
        local rm = reaper.GetRegionOrMarker(0, i, '')
        if reaper.GetRegionOrMarkerInfo_Value(0, rm, 'B_UISEL') ~= 0 then t.regionsMarkers[#t.regionsMarkers+1] = rm end
      end
      t.trackList = {}
      for i = 0, reaper.CountSelectedTracks(0) - 1 do
        local tr = reaper.GetSelectedTrack(0, i)
        local trackNum = reaper.GetMediaTrackInfo_Value(tr, 'IP_TRACKNUMBER')
        if paintBoxTrackFilter.value == nil or (paintBoxTrackFilter.value == 'odd') == (trackNum % 2 == 1) then t.trackList[#t.trackList+1] = tr end -- odd/even buttons narrow the selection
      end
      t.items, t.tracks = reaper.CountSelectedMediaItems(0), #t.trackList
      return t
    end

    local function paintRow(line)
      local chosen = line.targetType == paintBoxTargetType.value
      local bg = chosen and {84,84,84} or {38,38,38}
      local col = (line.hovered or chosen) and {210,210,210} or {90,90,90}
      line.col, line.label.text.col, line.bullet.col, line.bulletFill.col = bg, col, col, (line.n>0) and col or bg
    end
    
    El:rect{parent=paintPanel, flow=true, w=120, y=6, h=20, text={style=3, align=4, str='Selection to Color', col=textCol, wrap=true}, col=scriptBGcol, interactive=false}
    local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={200,0,0,0} }

    targetReadout = El:rect{parent=paintPanel, flow=true, r={toEdge, paintPanel, 'right', 1}, y=0, w=-6, minW=60, h=68, col=scriptBGcol, interactive=false,
      refresh = function(self)
        self.target = selectionTarget()
        if self.refreshPalette then self:refreshPalette(self.target) end
        local sig = self.target.tracks..','..self.target.items..','..#self.target.regionsMarkers
        if sig == self.sig then return end -- the counts haven't changed, no refresh needed
        self.sig = sig
        for i, targetType in ipairs(targetTypes) do
          local line = self.lines[i] 
          line.targetType, line.n = targetType, getTargetCount(self.target, targetType)
          line.label.text.str = getTargetStrings(targetType)..' : '..(line.n>0 and line.n or 'None')
          paintRow(line)
        end
        self:addToDirtyZone()
      end,
      onReaperChange = function(self) self:refresh() end}

    targetReadout.lines = {}
    for i = 1, 3 do
      targetReadout.lines[i] = El:primitive{parent=targetReadout, shape='roundRect', shapeRounding=10, x=0, y=(i-1)*24, w=1, h=20, r={toEdge, targetReadout, 'right', 1}, col={238,38,38},
        onMouseOver = function(self)
          if not self.hovered then self.hovered = true; paintRow(self); self:addToDirtyZone() end -- track hovered has already happened to avoid spamming redraws
        end,
        onMouseAway = function(self) if self.hovered then self.hovered = nil; paintRow(self); self:addToDirtyZone() end end,
        mouseWheel = wheelToPanelScrollbar,
        onMouseDown = function(self)
          if self.targetType == paintBoxTargetType.value and paintBoxTrackFilter.value == nil then return end -- already the target, nothing to change
          paintBoxTargetType.value, paintBoxTrackFilter.value = self.targetType, nil -- choosing any row turns odd/even off
          reaper.SetExtState(sTitle, 'paintBoxTargetType', self.targetType, true)
          doPopulate = true
        end}
      targetReadout.lines[i].bullet = El:circle{parent=targetReadout.lines[i], x=5, y=5, w=10, h=10, col=textCol, interactive=false}
      targetReadout.lines[i].bulletFill = El:circle{parent=targetReadout.lines[i], x=7, y=7, w=6, h=6, col={38,38,38}, interactive=false}
      targetReadout.lines[i].label = El:rect{parent=targetReadout.lines[i], x=14, y=0, w=(i==1) and -70 or 0,  minW=(i==1) and 84 or nil, h=20, r={toEdge, targetReadout.lines[i], 'right', 1}, col={0,0,0,0}, interactive=false,
        text={style=2, align=4, str='', col=textCol, wrap=false}} 
    end
    local tracksRow = targetReadout.lines[1]
    local function trackFilterButton(filter, label, y) -- odd/even track selection filter
      local isOn = paintBoxTrackFilter.value == filter
      return El:toggleValueButton{parent=tracksRow, shape='roundRect', shapeRounding=8, x=2, y=y, w=32, h=16, flow=true,
        col=isOn and {19,189,153} or scriptBGcol,
        text={style=1, align=5, str=label, col=isOn and {30,30,30} or {90,90,90}, mouseOverCol= isOn and {45,79,71} or textCol, padding=0},
        getValue = function(self) return (paintBoxTrackFilter.value == filter) and 1 or 0 end,
        onToggle = function(self, currentValue)
          if currentValue == 1 then paintBoxTrackFilter.value = nil
          else
            paintBoxTargetType.value, paintBoxTrackFilter.value = 'tracks', filter
            reaper.SetExtState(sTitle, 'paintBoxTargetType', 'tracks', true)
          end
          doPopulate = true
        end}
    end
    tracksRow.oddButton = trackFilterButton('odd', 'ODD', 2)
    tracksRow.evenButton = trackFilterButton('even', 'EVEN')
    targetReadout:refresh()

    selectionPalette = El:rect{parent=paintPanel, x=0, y=0, flow=true, w=0, h=0, r={toEdge, paintPanel, 'right', 1}, col={0,0,255,0}, innerPadding=2}
    local function refreshSelectionPalette(self, target) -- rebuild the swatches if the selection's colours have changed. Called from targetReadout.refresh
      local cols, sig = getSelectionCols(target)
      if sig == selectionPalette.sig then return end
      selectionPalette.sig, selectionCols = sig, cols
      for _, c in pairs(selectionPalette.children or {}) do c:purge() end
      selectionPalette.children, selectionPalette.scaledH = nil, 0
      makeSwatches(selectionPalette, selectionCols)
      doArrange = true
    end
    targetReadout.refreshPalette = refreshSelectionPalette
    refreshSelectionPalette(targetReadout, targetReadout.target)

    --local lineBreak = El:rect{parent=paintPanel, x=-6, y=-6, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,0,200,0} } 
    if wheelsTarget == 1 then makeHSBwheels() end
    
    local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,0,200,0} } 
    div = El:rect{parent=paintPanel, x=0, y=0, h=1, w=-6, flow=true,  r={toEdge, paintPanel, 'right', 1}, interactive=false, col=divCol }
    
    if not palettes then palettes = loadPalettes() end
    if #palettes > 0 then
      local paletteIdx, paletteOptions = 1, {}
      for i, palette in ipairs(palettes) do if palette.name == selectedPaletteName.value then paletteIdx = i end end
      selectedPaletteName.value = palettes[paletteIdx].name
      for i, palette in ipairs(palettes) do
        paletteOptions[i] = {title=palette.name, value=palette.name,
          fillSubRow = function(container) -- function to fill the strip under the name with this palette's colours, if fillSubRow exists in values[i].subRow it as called per-row when the dropdown is built
            local rectW = container.w / #palette.cols
            for j, col in ipairs(palette.cols) do El:rect{parent=container, x=(j-1)*rectW, y=0, w=rectW, h=container.h, col=col, interactive=false} end
          end }
      end

      El:rect{parent=paintPanel, flow=true, w=60, y=6, h=20, text={style=3, align=4, str='Palette', col=textCol, wrap=true}, col=scriptBGcol, interactive=false}
      El:dropDown{parent=paintPanel, flow=true, x=0, y=0, w=90, h=20, text={col=textCol}, values=paletteOptions, value=selectedPaletteName, selectedIndex=paletteIdx, 
        dropStyle = dropStyle_1, subRowH=10, subRowGapY=-6,
        onChange = function(index) selectedPaletteName.value = palettes[index].name; doPopulate = true end }
      local lineBreak = El:rect{parent=paintPanel, x=0, y=0, flow=true, h=1, w=-6, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,200,0,0} }
      local filePalette = El:rect{parent=paintPanel, flow=true, x=0, y=0, w=0, h=200, r={toEdge, paintPanel, 'right', 1}, col={0,0,255,0}, innerPadding=2}
      makeSwatches(filePalette, palettes[paletteIdx].cols)
      
      local recolR = El:rect{parent=paintPanel, flow=true, w=90, h=30, col={255,120,0,0}, interactive=false}
      El:button{parent=recolR, x=0, y=0, w=30, h=30, img='recolor', toolTip='Recolor project using this palette', mouseWheel = wheelToPanelScrollbar,
        onMouseDown = function(self) -- recolour every custom coloured track, mapping each unique colour to one from this palette
          local randpal, colmap, cnt = {}, {}, 1

          reaper.Undo_BeginBlock()
          for i = 0, reaper.CountTracks(0)-1 do
            local track = reaper.GetTrack(0, i)
            local trackCol = reaper.GetTrackColor(track)
            if trackCol ~= 0 then -- it has a custom colour
              if colmap[trackCol] == nil then
                if cnt > #randpal then addRandPalette(randpal, palettes[paletteIdx].cols) end -- run out of palette, invent new slightly different colours
                colmap[trackCol] = cnt
                cnt = cnt + 1
              end
              local newCol = randpal[colmap[trackCol]]
              reaper.SetTrackColor(track, reaper.ColorToNative(newCol[1], newCol[2], newCol[3]))
            end
          end
          reaper.Undo_EndBlock('Recolor using palette', -1)
          reaper.ThemeLayout_RefreshAll(); reaper.UpdateArrange()
          doPopulate = true -- the project's colours have changed, so the swatches above need rebuilding
        end }
      El:rect{parent=recolR, flow=true, x=0, y=0, w=60, h=30, col={0,255,0,0}, text={str='Recolor all tracks', style=2, align=4, wrap=true, col=textCol} }
      
      local randR = El:rect{parent=paintPanel, flow=true, w=90, h=30, col={0,120,255,0}, interactive=false}
      El:button{parent=randR, x=0, y=0, w=30, h=30, img='dice', toolTip='Apply random colors from this palette', mouseWheel = wheelToPanelScrollbar,
        onMouseDown = function(self) applyColToSelection(nil, palettes[paletteIdx].cols) end }
      El:rect{parent=randR, flow=true, x=0, y=0, w=60, h=30, col={0,255,0,0}, text={str='Random Colors', style=2, align=4, wrap=true, col=textCol} }
      
      
      local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,200,0,0} }
      div = El:rect{parent=paintPanel, x=0, y=6, h=1, w=-6, flow=true,  r={toEdge, paintPanel, 'right', 1}, interactive=false, col=divCol }
    end 
    
    El:rect{parent=paintPanel, flow=true, w=90, y=6, h=20, text={style=3, align=4, str='User Palette', col=textCol, wrap=true}, col=scriptBGcol, interactive=false}
    local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={200,0,0,0} }
    local function addToUserPalette(col) -- what an armed eyedropper does with the colour it picks
      for _, c in ipairs(userPaletteCols) do if c[1]==col[1] and c[2]==col[2] and c[3]==col[3] then return end end -- already got that one
      userPaletteCols[#userPaletteCols+1] = col
      doPopulate = true
    end

    local userPalette = El:rect{parent=paintPanel, flow=true, x=0, y=0, w=0, h=100, r={toEdge, paintPanel, 'right', 1}, col={0,0,255,0}, innerPadding=2}
    local addSwatch = El:primitive{parent=userPalette, shape='roundRect', shapeRounding=4, flow=true, w=swatchDims.w, h=swatchDims.h, col=divCol, interactive=false }
    addSwatch.inner = El:primitive{parent=addSwatch, x=1,y=1,shape='roundRect', shapeRounding=4, flow=true, w=swatchDims.w-2, h=swatchDims.h-2, col=scriptBGcol, 
      text={style=3, align=5, str='+', col=textCol, wrap=true, mouseOverCol={220,220,220}},
      onMouseDown = function(self) eyedropper.arm(addToUserPalette) end }
    makeSwatches(userPalette, userPaletteCols, true) -- make the swatches, true allows rightClick to delete a swatch
    if #userPaletteCols == 0 then addSwatch.onArrange = function(self) fitParentToFlow(self) end end -- nothing picked yet, so the + is the last flow child and sizes the container
    El:button{parent=paintPanel, flow=true, x=0, y=0, w=30, h=30, img='save', toolTip='Save palette to file', mouseWheel = wheelToPanelScrollbar,
      onMouseDown = function(self) -- write the User Palette into palettes_user.txt as a named palette
        if #userPaletteCols == 0 then reaper.ShowMessageBox('Nothing to save.\n\nPick some colours with the + button.', 'User Palette is empty', 0); return end
        local path = slashFix(script_path..'/WT_GraphicalAnnex_Images/palettes_user.txt')
        local lines, file = {}, io.open(path, 'r')
        if file then for line in file:read('a'):gmatch('[^\r\n]+') do lines[#lines+1] = line end
          file:close()
        end
        local name, lineIdx, nameIsUnique = 'My palette', nil, false
        while nameIsUnique==false do
          local ok, input = reaper.GetUserInputs('Save palette', 1, 'Palette name', name)
          if not ok then return end -- cancelled
          name, lineIdx = input:gsub('[={}]', ''):match('^%s*(.-)%s*$'), nil -- { or } would break the file format, remove them
          for i, line in ipairs(lines) do if line:match('^%s*([^=\r\n]-)%s*=') == name then lineIdx = i end end -- name is already in use
          if name ~= '' then -- empty name, just ask again
            if lineIdx == nil then nameIsUnique = true
            elseif reaper.ShowMessageBox('You already have a palette called "'..name..'" in palettes_user.txt.\n\nOverwrite it?', 'Palette exists', 1)==1 then nameIsUnique = true
            end
          end
        end
        lines[lineIdx or #lines+1] = name..' = {'..colsToStr(userPaletteCols)..'}'
        file = io.open(path, 'w')
        if not file then reaper.ShowMessageBox('palettes_user.txt not found', 'File error', 0); return end
        file:write(table.concat(lines, '\n')..'\n')
        file:close()
        palettes, selectedPaletteName.value = nil, name -- clear the cached palettes so the new one gets loaded, then make it the selected palette
        doPopulate = true
      end
      }
    El:rect{parent=paintPanel, flow=true, x=-6, y=0, w=60, h=30, col={0,255,0,0}, text={str='Save Palette', style=2, align=4, wrap=true, col=textCol} }
    local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,200,0,0} }
    div = El:rect{parent=paintPanel, x=0, y=6, h=1, w=-6, flow=true,  r={toEdge, paintPanel, 'right', 1}, interactive=false, col=divCol }
    
    
    
    ---- Col Picker ----

    pickerCol = pickerCol or {0,0,0}
    local pickerHSB, pickerChanged, pickerHasCol, wheelsHidden = {h=0, s=0, bright=0}, nil, nil, false
    local picker, hueBar, hueMark, pickLineH, pickLineV, hueDrag, satDrag, previewSwatch, satBG -- made below, but setPickerHSB closes over them

    local function applyPickerHasCol() -- furniture that only makes sense if there's a colour (the pickerHasCol boolean)
      previewSwatch.emptyRing:setOffStage(pickerHasCol)
      previewSwatch.pickableCol = pickerHasCol -- previewSwatch may or may not have content for an armed eyedropper
      hueMark:setOffStage(not pickerHasCol);  pickLineH:setOffStage(not pickerHasCol); pickLineV:setOffStage(not pickerHasCol)
      previewSwatch.toolTip = pickerHasCol and 'Right Click to clear' or '' -- ''
    end

    local function readSelectionCol()
      local r, g, b = 0, 0, 0
      if extPickedCol then r, g, b, pickerHasCol, extPickedCol = extPickedCol[1], extPickedCol[2], extPickedCol[3], true, nil -- extPicker just gave a color and repopulated, use that
      else
        local firstObj = targetObjects()[1] -- mixed colour stuff might be selected, treat as if just the first
        local nativeCol = firstObj and getCustomCol(firstObj) or 0
        pickerHasCol = nativeCol & customColFlag ~= 0 -- customColFlag and customColMask are hex flag nonsense, see col section
        if pickerHasCol then r, g, b = reaper.ColorFromNative(nativeCol & customColMask) end
      end
      pickerCol[1], pickerCol[2], pickerCol[3] = r, g, b
      pickerHSB.h, pickerHSB.s, pickerHSB.bright = RGBtoHSB(r, g, b)
      if not pickerHasCol then pickerHSB.h = 170 end -- default hue for empty state
    end
    readSelectionCol()

    local function pickerSB()
      if pickerHasCol then return pickerHSB.s, pickerHSB.bright end
      return 0.5, 0.5 -- defaults for empty state
    end

    local function setPickerHSB(h, s, bright)
      h, s, bright = h%360, math.Clamp(s,0,1), math.Clamp(bright,0,1) -- hue just goes round and round
      if h ~= pickerHSB.h then picker:addToDirtyZone() end
      if pickerHasCol then
        if s ~= pickerHSB.s or bright ~= pickerHSB.bright then hueBar:addToDirtyZone() end
      else
        pickerHasCol = true -- it will do now
        applyPickerHasCol()
        hueBar:addToDirtyZone()
      end
      pickerHSB.h, pickerHSB.s, pickerHSB.bright = h, s, bright
      pickerCol[1], pickerCol[2], pickerCol[3] = HSBtoRGB(h, s, bright)
      previewSwatch:addToDirtyZone()
      pickerChanged = true
      doArrange = true
    end

    local function mouseFraction(el) -- mouse xy as 0-1 of their distance through this el's wh
      return math.Clamp((gfx.mouse_x - (el.arrX or 0))/(el.arrW or 1), 0, 1), math.Clamp((gfx.mouse_y - (el.arrY or 0))/(el.arrH or 1), 0, 1)
    end

    local function eyedropIfArmed(self, h, s, bright) -- eyedrop the col on the initial click, and then mark it as eyedropped so it doesn't drag
      if not eyedropper.armed then return end
      self.eyedropped = true
      eyedropper.pick({HSBtoRGB(h, s, bright)})
    end
    
    previewSwatch = El:primitive{parent=paintPanel, flow=true, x=0, y=6, shape='roundRect', shapeRounding=4, w=swatchDims.w, h=swatchDims.h, col=pickerCol, pickableCol=pickerHasCol, mouseWheel = wheelToPanelScrollbar,
      onMouseDownRight = function(self) applyColToSelection(noCol) end,
      onMouseDown = function(self)
        if eyedropper.armed then eyedropper.pick(self.col); return end
        chooseCol(pickerHasCol and pickerCol or nil, function(col)
          extPickedCol = {reaper.ColorFromNative(col)}
          if getTargetCount()>0 then applyColToSelection(extPickedCol) end
        end)
      end}
    
    previewSwatch.emptyRing = El:primitive{parent=previewSwatch, x=0, y=0, shape='roundRect', shapeRounding=4, w=swatchDims.w, h=swatchDims.h, col=divCol, interactive=false} 
      El:primitive{parent=previewSwatch.emptyRing, x=1, y=1, shape='roundRect', shapeRounding=4, w=swatchDims.w-2, h=swatchDims.h-2, col=scriptBGcol, interactive=false}
    El:rect{parent=paintPanel, flow=true, r={toEdge, paintPanel, 'right', 1}, y=0, h=20, text={style=3, align=4, str='Direct Color', col=textCol, padding=3}, col=scriptBGcol, interactive=false} 

    local function setWheelsHidden(hidden)
      if hidden == wheelsHidden then return end
      wheelsHidden = hidden; hueDrag:setOffStage(hidden); satDrag:setOffStage(hidden)
      doArrange = true
    end

    --local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,0,200,0} }
    local hueBG = El:primitive{parent=paintPanel, flow=true, x=0, y=4, w=0, h=0, shape='roundRect', shapeRounding=4, innerPadding=4, col={38,38,38}, interactive=false,
      onArrange = function(self) -- also calculates a load of child stuff so it can so the wheelsHidden swap
        local function measureField(hueW, margin) return self.parent.arrW - hueW - margin - 20*scaleMult end -- returns the length of a side of the sqaure field
        setWheelsHidden(measureField(48*scaleMult, 6*scaleMult) < 140*scaleMult)
        local hueW, margin, reserve
        if wheelsHidden then hueW, margin, reserve = 24*scaleMult, 4*scaleMult, 4*scaleMult
        else hueW, margin, reserve = 48*scaleMult, 6*scaleMult, swatchDims.h*scaleMult + 8*scaleMult
        end
        local fieldH = math.Clamp(measureField(hueW, margin), 40*scaleMult, 300*scaleMult)
        local boxedField = fieldH + 8*scaleMult
        self.arrW, self.scaledW, self.arrH, self.scaledH = hueW, hueW, boxedField, boxedField
        local satX = margin - 6*scaleMult
        satBG.x, satBG.scaledX, satBG.scaledW, satBG.scaledH = satX/scaleMult, satX, boxedField, fieldH + 4*scaleMult + reserve
        picker.scaledH = -reserve -- bottom wheel is gone
      end}

    hueDrag = El:dragWheel{parent=hueBG, flow=true, x=0, y=0, w=20, h=-4, b={toEdge, hueBG, 'bottom', 1}, inset=0, 
      onMouseDown = function(self) if not dragStart then self.dragFrom = pickerHSB.h end end,
      onDrag = function(dX, dY, self) setPickerHSB(self.dragFrom - dY*360/self.dragSpan, pickerSB()) end }

    hueBar = El:stripFill{parent=hueBG, flow=true, x=0, y=0, w=16, h=-4, b={toEdge, hueBG, 'bottom', 1}, col={0,255,0}, axis='y', pickableCol=true, mouseWheel = wheelToPanelScrollbar,
      colAt = function(i, n) return HSBtoRGB(360-360*i/n, pickerSB()) end,
      onMouseDown = function(self) local _, down = mouseFraction(self); eyedropIfArmed(self, 360 - down*360, pickerSB()) end,
      onDrag = function(dX, dY, self)
        if self.eyedropped then return end
        local _, down = mouseFraction(self)
        setPickerHSB(360 - down*360, pickerSB())
      end }
    hueMark = El:rect{parent=hueBar, x=-2, w=20, h=1, col={255,255,255,150}, interactive=false, ignoreParentClippedHidden=true,
      onArrange = function(self) self.arrY = (self.parent.arrY or 0) + toNearestPixel(((360-pickerHSB.h)/360) * ((self.parent.arrH or 0) - scaleMult)) end }
      El:rect{parent=hueMark, x=0, y=-1, w=20, h=1, col={0,0,0,80}, interactive=false, ignoreParentClippedHidden=true} -- shadow

    satBG = El:primitive{parent=paintPanel, flow=true, shape='roundRect', shapeRounding=4, innerPadding=4, col={38,38,38}, interactive=false} 

    picker = El:stripFill{parent=satBG, flow=true, x=0, y=0, w=-4, r={toEdge, satBG, 'right', 1}, h=-(swatchDims.h + 8), b={toEdge, satBG, 'bottom', 1}, col={0,255,0}, axis='x', pickableCol=true, mouseWheel = wheelToPanelScrollbar,
      colAt = function(i, w) local r,g,b = HSBtoRGB(pickerHSB.h, i/w, 1); return r,g,b, 0,0,0 end, 
      onMouseDown = function(self)
        local across, down = mouseFraction(self)
        eyedropIfArmed(self, pickerHSB.h, across, 1 - down)
      end,
      onDrag = function(dX, dY, self)
        if self.eyedropped then return end
        local across, down = mouseFraction(self)
        setPickerHSB(pickerHSB.h, across, 1 - down)
      end }
    pickLineH = El:rect{parent=picker, x=-2, w=2, r={toEdge, picker, 'right', 1}, h=1, col={255,255,255,120}, interactive=false, ignoreParentClippedHidden=true, 
      onArrange = function(self) self.arrY = (self.parent.arrY or 0) + toNearestPixel((1-pickerHSB.bright) * ((self.parent.arrH or 0) - scaleMult)) end }
    pickLineV = El:rect{parent=picker, x=0, w=1, y=-2, h=2, b={toEdge, picker, 'bottom', 1}, col={255,255,255,120}, interactive=false, ignoreParentClippedHidden=true,
      onArrange = function(self) self.arrX = (self.parent.arrX or 0) + toNearestPixel(pickerHSB.s * ((self.parent.arrW or 0) - scaleMult)) end }

    satDrag = El:dragWheel{parent=satBG, y=-(swatchDims.h + 8), t={toEdge, satBG, 'parentBottom', 1}, h=swatchDims.h, w=-4, r={toEdge, satBG, 'right', 1}, inset=0, 
      onMouseDown = function(self) if not dragStart then self.dragFrom = pickerHSB.s end end,
      onDrag = function(dX, dY, self) local _, bright = pickerSB(); setPickerHSB(pickerHSB.h, self.dragFrom + dX/self.dragSpan, bright) end } 

    applyPickerHasCol()
  
    local function bakePickerCol(self) -- gets appended to mouseUp & mouseAway of things that do live col preview, to bake that col to selection
      self.eyedropped = nil -- stop it buggering future drags
      if not pickerChanged then return end
      pickerChanged = nil
      if getTargetCount() == 0 then return end
      applyColToSelection(pickerCol)
    end
    for _, pickEl in ipairs({picker, hueBar, hueDrag, satDrag}) do
      pickEl.mouseUp = appendToFunc(pickEl.mouseUp, bakePickerCol)
      pickEl.mouseAway = appendToFunc(pickEl.mouseAway, bakePickerCol)
    end

    satBG.onReaperChange = function(self)
      if pickerChanged then return end
      local oldHasCol, oldR, oldG, oldB = pickerHasCol, pickerCol[1], pickerCol[2], pickerCol[3]
      readSelectionCol(); applyPickerHasCol()
      if pickerHasCol == oldHasCol and pickerCol[1] == oldR and pickerCol[2] == oldG and pickerCol[3] == oldB then return end -- the selection colour hasn't changed, nothing to redraw
      previewSwatch:addToDirtyZone(); picker:addToDirtyZone(); hueBar:addToDirtyZone()
      doArrange = true
    end
    
    local lineBreak = El:rect{parent=paintPanel, x=-6, y=0, flow=true, h=1, w=1, r={toEdge, paintPanel, 'right', 1},  interactive=false, col={0,0,200,0} } 
    div = El:rect{parent=paintPanel, x=0, y=0, h=1, w=-6, flow=true,  r={toEdge, paintPanel, 'right', 1}, interactive=false, col=divCol }
    
    

    local ccsIdx = paramIdxGet('Custom Color Strength')
    local _, _, ccsValue, _, ccsMin, ccsMax = reaper.ThemeLayout_GetParameter(ccsIdx)
    local themeColStrength = {value = ccsValue or 0}
    
    local colStr = El:rect{parent=paintPanel, flow=true, w=60, y=6, h=26, interactive=false}
    local ccsKnob, ccsReadout = El:sweepIndicatorKnob{parent=colStr, flow=true, x=0, y=0, circleSize=26, value=themeColStrength, valMin=ccsMin or 0, valMax=ccsMax or 255, decimals=0,
      colOutline={82,82,82}, colBG={38,38,38}, colSweep={181,181,181}, startAngleOffs=10, endAngleOffs=10, dragGearing=0.5, text={style=2, str=''},
      readout={x=2, y=2, w=32, h=22, flow=true, ignoreParentClippedHidden=true} }
    El:rect{parent=paintPanel, flow=true, x=0, w=86, y=0, h=26, text={style=2, align=4, str='Theme Color Strength', col=textCol, wrap=true}, col=scriptBGcol, interactive=false}

    El:rect{parent=paintPanel, w=0, h=0, interactive=false, valueDependantOf={ccsKnob, ccsReadout},
      onValueChange = function(self)
        if string.sub(themeTitle,1,11)=='Default_7.0' and ccsIdx >= 0 then paramSet(ccsIdx, themeColStrength.value)
        elseif not self.wrongThemeAsked then -- else not Default 7.0 theme, less stuff will work
          self.wrongThemeAsked = true -- stop the message box from asking again every pixel of the drag
          local v = reaper.ShowMessageBox('This control adjusts a parameter of the Default 7.0 Theme, it is not available with "'..themeTitle..'.ReaperTheme" .\n\nSwitch to the Default 7.0 Theme?', 'Wrong theme in use', 1)
          if v==1 then switchTheme('Default_7.0.ReaperTheme'); doPopulate = true end
        end
      end }

    panelScrollbar = El:scrollbar{parent=paintPanel, drawBlock=drawBlockIndex.fixedContent, x=-10, y=0, w=10, minThumbH=16, wheelGearing=10}
    paintPanel.mouseWheel = wheelToPanelScrollbar

  else
  
  
  
    ---- populate settings page ----
    
    
    currentPageIsScrollBuffer = false -- the settings page has its own scrollbar, it doesn't follow Reaper's scroll
    if trackContainer then trackContainer=nil end

    settingsPage = El:rect{parent=canvas, drawBlock=drawBlockIndex.content, x=0, y=rulerHeight or 50, w=0, h=0, r={toEdge, canvas, 'right', 1}, b={toEdge, canvas, 'bottom', 1}, innerPadding=10, excludeFromDirtyZone=true,
      isScrollbarParentY=true, scrollY = 0, onArrange = function(self) drawBlockBoundsEls[drawBlockIndex.content] = self end}
    settingsPage.bgFill = El:rect{parent=settingsPage, x=-10, y=-10, w=0, h=0, r={toEdge, settingsPage, 'right', 1}, col=scriptBGcol, interactive=false, ignoreParentClippedHidden=true, ignoreScrollY=true,
      onArrange = function(self) self.arrH = self.parent.scrollContentH or self.parent.arrH or 0; self.scaledH = self.arrH end} -- fill the background with scriptBGcol
    local textCol = {200,200,200} 
    stylingBG = El:rect{parent=settingsPage, x=0, y=0, w=200, h=400, interactive=false, col={50,0,255,0}, ignoreParentClippedHidden = true}
    
    El:rect{parent=stylingBG, x=0, y=0, w=200, h=30, text={style=3, align=5, str='Cable Styling', col=textCol}, col={0,100,40,0}, interactive=false} -- title
    El:rect{parent=stylingBG, x=50, y=30, w=100, h=1, col={100,100,100}, interactive=false} -- div
    
    El:rect{parent=stylingBG, x=0, y=10, flow=true, w=140, h=20, text={style=2, align=6, str='Preview on toolbar ', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=stylingBG, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return toolbarCablePreviews end,
      onToggle = function(self, currentValue) if currentValue==1 then toolbarCablePreviews=0 else toolbarCablePreviews=1 end end
    }
    
    radioBG = El:rect{parent=stylingBG, x=0, y=6, w=200, h=332, interactive=false, img='borderBox', ignoreParentClippedHidden = true, flow=true} 
    El:radioButtons{parent=radioBG, x=0, y=0, w=200, h=20, gutter=0, interactive=false, col={0,0,0,0}, ignoreParentClippedHidden = true, flow=true,
      text={col=textCol, mouseOverCol={240,240,240}}, value=cableStylingPage,
      entries = { 
        {title='master', label='Master/Parent send'},
        {title='send', label='Sends'},
        {title='send3plus', label='Sends (to channel 3+)'},
        {title='sendMute', label='Sends (muted)'},
        {title='sendMidi', label='Sends (MIDI only)'},
        {title='receive', label = 'Receives'},
        {title='receive3plus', label = 'Receives (to channel 3+)'},
        {title='receiveMute', label = 'Receives (muted)'},
        {title='receiveMidi', label = 'Receives (MIDI only)'}
        } -- entry titles need to match cableStyleAssign titles
      }
    
    local cellStyleNames = {}
    for i, style in ipairs(cableStyles) do table.insert(cellStyleNames, style.name) end -- table of names for the styles dropdown
    
    cableStyling = El:rect{parent=radioBG, x=0, y=0, flow=true, w=200, h=138, col={0,100,255,0}, interactive=false} -- the box of stuff chosen by the radio buttons
    El:rect{parent=cableStyling, x=0, y=8, w=100, h=16, text={style=2, align=6, str='cable style : ', col=textCol}, col={0,255,0,0}, interactive=false}
    El:dropDown{parent=cableStyling, x=100, y=6, w=80, h=20, text={col=textCol}, dropStyle = dropStyle_1,
      options=cellStyleNames, selectedIndex=cableStyleAssign[cableStylingPage.value],
      onChange=function(index, value, self)
        cableStyleAssign[cableStylingPage.value] = math.tointeger(index)
        self.selectedIndex = index
        self:addToDirtyZone()
      end
    }

    cableColPresetsOldestIdx = extNum('cableColPresetsOldestIdx', 7) -- the next user col to get overwritten is the oldest
    for i = 7, 12 do -- load cols 7-12 from ExtState
      if reaper.HasExtState(sTitle, 'cableColPreset'..i) then
        local colorNative = tonumber(reaper.GetExtState(sTitle, 'cableColPreset'..i))
        if colorNative then
          local r, g, b = reaper.ColorFromNative(colorNative)
          cableColPresets[i] = {r, g, b}
        end
      end
    end

    local cableType = cableStylingPage.value
    local colChooser = El:rect{parent=cableStyling, x=16, y=32, w=170, h=74, col={100,50,50,0}, cableType=cableType}
    colChooser.rollerFill = El:primitive{parent=colChooser, x=47, y=9, w=78, h=52, shape='poly', coords={{2,26},{26,2},{77,52},{28,52}}, col=cableCols[cableType], interactive=false}
    colChooser.roller = El:button{parent=colChooser, x=48, y=10, w=78, h=52, img='colChooser',
      onMouseDown = function(self)
        chooseCol(cableCols[cableType], function(col)
          local newCol = {reaper.ColorFromNative(col)}
          cableCols[cableType] = newCol
          local colExists = false
          for i, preset in ipairs(cableColPresets) do -- check if this col is already in cableColPresets, if not add it
            if preset[1] == newCol[1] and preset[2] == newCol[2] and preset[3] == newCol[3] then
              colExists = true; break
            end
          end
          if not colExists then -- col not in cableColPresets, so add it
            cableColPresets[cableColPresetsOldestIdx] = {newCol[1], newCol[2], newCol[3]}
            cableColPresetsOldestIdx = cableColPresetsOldestIdx + 1 -- mark the next slot to be overwritten
            if cableColPresetsOldestIdx > 12 then cableColPresetsOldestIdx = 7 end
          end
        end)
      end
    }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=11,  y=6,  presetCol=cableColPresets[1] }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=33,  y=6,  presetCol=cableColPresets[2] }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=0,   y=26, presetCol=cableColPresets[3] }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=22,  y=26, presetCol=cableColPresets[4] }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=11,  y=46, presetCol=cableColPresets[5] }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=33,  y=46, presetCol=cableColPresets[6] }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=117, y=6,  presetCol=cableColPresets[7]  or {51,51,51} }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=139, y=6,  presetCol=cableColPresets[8]  or {51,51,51} }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=128, y=26, presetCol=cableColPresets[9]  or {51,51,51} }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=150, y=26, presetCol=cableColPresets[10] or {51,51,51} }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=117, y=46, presetCol=cableColPresets[11] or {51,51,51} }
    El:colPreset{parent=colChooser, target=cableCols[colChooser.cableType], x=139, y=46, presetCol=cableColPresets[12] or {51,51,51} }
    
    El:rect{parent=cableStyling, x=0, y=108, w=154, h=20, text={style=2, align=6, str='use track custom color : ', col=textCol}, col={0,100,40,0}, interactive=false}
    El:button{parent=cableStyling, x=154, y=108, w=32, h=20, img='switch_off', 
      onReaperChange = function(self)
        if cableUseCCol[cableStylingPage.value] == 1 then self.img, self.imgIdx = 'switch_on', nil
        else self.img, self.imgIdx = 'switch_off', nil
        end
      end,
      onMouseDown = function(self)
        if cableUseCCol[cableStylingPage.value] ~= 1 and self.img == 'switch_off' then cableUseCCol[cableStylingPage.value] = 1
        elseif self.img == 'switch_on' then cableUseCCol[cableStylingPage.value] = 0
        end
        self:onReaperChange()
      end
    }
    
    
    setSends = El:rect{parent=settingsPage, x=0, y=0, w=200, h=186, interactive=false, col={0,60,128,0}, ignoreParentClippedHidden = true, flow=true}
    El:rect{parent=setSends, x=0, y=0, w=200, h=30, text={style=3, align=5, str='Sends', col=textCol}, col={0,100,40,0}, interactive=false} -- title
    El:rect{parent=setSends, x=50, y=30, w=100, h=1, col={100,100,100}, interactive=false} -- div
    El:rect{parent=setSends, x=0, y=12, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Allow drag enable/disable of the master/parent send', col=textCol}, 
      col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setSends, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return allowMasterParentDrag end,
      onToggle = function(self, currentValue) if currentValue==1 then allowMasterParentDrag=0 else allowMasterParentDrag=1 end end
    }
    El:rect{parent=setSends, x=0, y=16, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Mousewheel adjusts the send level of a cable', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setSends, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return allowCableMousewheel end,
      onToggle = function(self, currentValue) if currentValue==1 then allowCableMousewheel=0 else allowCableMousewheel=1 end end
    }
    El:rect{parent=setSends, x=0, y=12, w=130, h=26, flow=true,
      text={style=2, align=6, str='Show recent destination shortcuts', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    El:sweepIndicatorKnob{parent=setSends, x=4, y=0, circleSize=26, flow=true, value=maxRecentSendTargets, valMin=0, valMax=6, decimals=0,
      colOutline={82,82,82}, colBG={38,38,38}, colSweep={181,181,181}, startAngleOffs=10, endAngleOffs=10, dragGearing=0.1, text={style=2, str=''},
      readout={x=4, y=2, w=26, h=22, units={units='', style=2, col={120,120,120}}, flow=true, ignoreParentClippedHidden=true} }
    
    El:rect{parent=setSends, x=0, y=10, w=130, h=26, flow=true,
      text={style=2, align=6, str='Show most used destination shortcuts', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    
    El:sweepIndicatorKnob{parent=setSends, x=4, y=0, circleSize=26, flow=true, value=maxPopularSends, valMin=0, valMax=6, decimals=0,
      colOutline={82,82,82}, colBG={38,38,38}, colSweep={181,181,181}, startAngleOffs=10, endAngleOffs=10, dragGearing=0.1, text={style=2, str=''},
      readout={x=4, y=2, w=26, h=22, units={units='', style=2, col={120,120,120}}, flow=true, ignoreParentClippedHidden=true} }
      
      
     
    setFolders = El:rect{parent=settingsPage, x=0, y=0, w=200, h=242, interactive=false, col={0,60,128,0}, ignoreParentClippedHidden = true, flow=true}
    El:rect{parent=setFolders, x=0, y=4, w=200, h=30, text={style=3, align=5, str='Folders', col=textCol}, col={0,100,40,0}, interactive=false} -- title
    El:rect{parent=setFolders, x=50, y=30, w=100, h=1, col={100,100,100}, interactive=false} -- div
    
    El:rect{parent=setFolders, x=0, y=12, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Apply folder changes in real time while dragging', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return 1-deferDraggedFolderChanges end,
      onToggle = function(self, currentValue) deferDraggedFolderChanges = currentValue end
    }
    
    El:rect{parent=setFolders, y=12, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Use TCP background color from the Default 7.0 theme', col=textCol}, interactive=false}
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return foldersPrefs.fpUseThemeBgCol end,
      onToggle = function(self, currentValue)
        if string.sub(themeTitle,1,11)=='Default_7.0' then
          if currentValue==1 then foldersPrefs.fpUseThemeBgCol=0 else foldersPrefs.fpUseThemeBgCol=1 end
        else -- else not Default 7.0 theme, less stuff will work
          local v = reaper.ShowMessageBox('This preference is a feature of the Default 7.0 Theme, it is not available with "'..themeTitle..'.ReaperTheme" .\n\nSwitch to the Default 7.0 Theme?', 'Wrong theme in use', 1)
          if v==1 then switchTheme('Default_7.0.ReaperTheme') end
        end 
      end
    }
    
    local colChooser = El:rect{parent=setFolders, x=16, y=0, flow=true, w=170, h=64, col={100,50,50,0}, rollerCol={255,0,0}}
    colChooser.rollerFill = El:primitive{parent=colChooser, x=-8, y=9, w=78, h=52, shape='poly', coords={{2,26},{26,2},{77,52},{28,52}}, col=foldersPrefs.fpBgCol, interactive=false}
    colChooser.roller = El:button{parent=colChooser, x=-7, y=10, w=78, h=52, img='colChooser',
      onMouseDown = function(self)
        chooseCol(foldersPrefs.fpBgCol, function(col)
          foldersPrefs.fpUseThemeBgCol=0
          foldersPrefs.fpBgCol[1], foldersPrefs.fpBgCol[2], foldersPrefs.fpBgCol[3] = reaper.ColorFromNative(col)
        end)
      end
    }
    El:colPreset{parent=colChooser, target=foldersPrefs.fpBgCol, x=62,  y=10, presetCol={128,128,128}, presetShape='swatch', doOnMouseDown=function() foldersPrefs.fpUseThemeBgCol=0 end}
    El:colPreset{parent=colChooser, target=foldersPrefs.fpBgCol, x=98,  y=10, presetCol={129,137,137}, presetShape='swatch', doOnMouseDown=function() foldersPrefs.fpUseThemeBgCol=0 end}
    El:colPreset{parent=colChooser, target=foldersPrefs.fpBgCol, x=134, y=10, presetCol={60,60,60}, presetShape='swatch', doOnMouseDown=function() foldersPrefs.fpUseThemeBgCol=0 end}
    El:rect{parent=colChooser, x=62, y=46, w=106, h=18, text={style=2, align=4, str='...else panel color', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    
    El:rect{parent=setFolders, x=0, y=10, flow=true, w=200, h=16, text={style=2, align=5, str='Show track buttons', col=textCol}, col={0,100,40,0}, interactive=false} -- title
    El:toggleValueButton{parent=setFolders, x=34, y=0, flow=true, w=22, h=22, img='button_trackPin', toolTip='Set track to Pinned',
      getValue = function(self) return foldersPrefs.fpShowPinButton end,
      onToggle = function(self, currentValue) if currentValue==1 then foldersPrefs.fpShowPinButton=0 else foldersPrefs.fpShowPinButton=1 end end
    }
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=22, h=22, img='button_trackHide', toolTip='Set track to Hidden',
      getValue = function(self) return foldersPrefs.fpShowHideButton end,
      onToggle = function(self, currentValue) if currentValue==1 then foldersPrefs.fpShowHideButton=0 else foldersPrefs.fpShowHideButton=1 end end
    }
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=22, h=22, img='button_freeze', toolTip='Freeze track',
      getValue = function(self) return foldersPrefs.fpShowFreezeButton end,
      onToggle = function(self, currentValue) if currentValue==1 then foldersPrefs.fpShowFreezeButton=0 else foldersPrefs.fpShowFreezeButton=1 end end
    }
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=22, h=22, img='button_spacer', toolTip='Track spacer above',
      getValue = function(self) return foldersPrefs.fpShowSpacerButton end,
      onToggle = function(self, currentValue) if currentValue==1 then foldersPrefs.fpShowSpacerButton=0 else foldersPrefs.fpShowSpacerButton=1 end end
    }
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=22, h=22, img='button_lanes', toolTip='Fixed item lanes',
      getValue = function(self) return foldersPrefs.fpShowFLButton end,
      onToggle = function(self, currentValue) if currentValue==1 then foldersPrefs.fpShowFLButton=0 else foldersPrefs.fpShowFLButton=1 end end
    }
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=22, h=22, img='button_lockHeight', toolTip='Lock height',
      getValue = function(self) return foldersPrefs.fpShowLockHeightButton end,
      onToggle = function(self, currentValue) if currentValue==1 then foldersPrefs.fpShowLockHeightButton=0 else foldersPrefs.fpShowLockHeightButton=1 end end
    }
    
    El:rect{parent=setFolders, x=0, y=6, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Show vertical track label', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setFolders, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return foldersPrefs.fpShowTrackLabel end,
      onToggle = function(self, currentValue) foldersPrefs.fpShowTrackLabel = 1-currentValue end
    }
    
    
  
    setEnvs = El:rect{parent=settingsPage, x=0, y=0, w=200, h=218, interactive=false, col={0,60,128,0}, ignoreParentClippedHidden=true, flow=true}
    El:rect{parent=setEnvs, x=0, y=0, w=200, h=30, text={style=3, align=5, str='Envelopes', col=textCol}, col={0,100,40,0}, interactive=false}
    El:rect{parent=setEnvs, x=50, y=30, w=100, h=1, col={100,100,100}, interactive=false}
    
    local colChooser = El:rect{parent=setEnvs, x=16, y=32, w=170, h=74, col={100,50,50,0}, rollerCol={255,0,0}}
    colChooser.rollerFill = El:primitive{parent=colChooser, x=-8, y=9, w=78, h=52, shape='poly', coords={{2,26},{26,2},{77,52},{28,52}}, col=folderEnvDefCol, interactive=false}
    colChooser.roller = El:button{parent=colChooser, x=-7, y=10, w=78, h=52, img='colChooser',
      onMouseDown = function(self)
        chooseCol(folderEnvDefCol, function(col)
          folderEnvDefCol[1], folderEnvDefCol[2], folderEnvDefCol[3] = reaper.ColorFromNative(col)
        end)
      end
    }
    El:colPreset{parent=colChooser, target=folderEnvDefCol, x=62,  y=10, presetCol={0,168,126}, presetShape='swatch'}
    El:colPreset{parent=colChooser, target=folderEnvDefCol, x=98,  y=10, presetCol={129,137,137}, presetShape='swatch'}
    El:colPreset{parent=colChooser, target=folderEnvDefCol, x=134, y=10, presetCol={60,60,60}, presetShape='swatch'}
    El:rect{parent=colChooser, x=62, y=46, w=106, h=18, text={style=2, align=4, str='Panel Color', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    
    El:rect{parent=setEnvs, x=0, y=4, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Send envelope panels take custom color from track', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setEnvs, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return folderColSendEnvs end,
      onToggle = function(self, currentValue) folderColSendEnvs = 1-currentValue end
    }
    El:rect{parent=setEnvs, x=0, y=12, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Envelopes in lanes show name on panel', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setEnvs, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return envLaneEnvsName end,
      onToggle = function(self, currentValue) envLaneEnvsName = 1-currentValue end
    }
    El:rect{parent=setEnvs, x=0, y=10, flow=true, w=200, h=16, text={style=2, align=5, str='Show envelope buttons', col=textCol}, col={0,100,40,0}, interactive=false} -- title
    El:toggleValueButton{parent=setEnvs, x=68, y=2, flow=true, w=16, h=16, img='button_envToLane', toolTip='Move to other lane',
      getValue = function(self) return envsPrefs.epShowLaneButton end,
      onToggle = function(self, currentValue) if currentValue==1 then envsPrefs.epShowLaneButton=0 else envsPrefs.epShowLaneButton=1 end end
    }
    El:toggleValueButton{parent=setEnvs, x=4, y=0, flow=true, w=16, h=16, img='button_envHide', toolTip='Hide envelope',
      getValue = function(self) return envsPrefs.epShowHideButton end,
      onToggle = function(self, currentValue) if currentValue==1 then envsPrefs.epShowHideButton=0 else envsPrefs.epShowHideButton=1 end end
    }
    El:toggleValueButton{parent=setEnvs, x=4, y=0, flow=true, w=16, h=16, img='button_envClear', toolTip='Clear envelope',
      getValue = function(self) return envsPrefs.epShowClearButton end,
      onToggle = function(self, currentValue) if currentValue==1 then envsPrefs.epShowClearButton=0 else envsPrefs.epShowClearButton=1 end end
    }
    
    setScript = El:rect{parent=settingsPage, x=0, y=0, w=200, h=290, interactive=false, col={0,60,128,0}, ignoreParentClippedHidden = true, flow=true}
    El:rect{parent=setScript, x=0, y=0, w=200, h=30, text={style=3, align=5, str='Script Preferences', col=textCol}, col={0,100,40,0}, interactive=false} -- title
    El:rect{parent=setScript, x=50, y=30, w=100, h=1, col={100,100,100}, interactive=false} -- div

    El:rect{parent=setScript, x=0, y=12, w=160, h=20, flow=true, text={style=2, align=6, wrap=true, str='Automatically run this script when Reaper starts', col=textCol}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setScript, x=0, y=0, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return startWithReaper end,
      onToggle = function(self, currentValue)
        if currentValue==1 then startWithReaper=0 else startWithReaper=1 end

        local namedCmd = reaper.ReverseNamedCommandLookup(_cmdID)
        local startupBlockStart, startupBlockEnd = '-- -- WT Graphical Annex -->', '-- <-- WT Graphical Annex --'
        local path = slashFix(reaper.GetResourcePath() .. '/Scripts/__startup.lua')

        local contents = '' -- if the file doesn't exist then build from nothing
        local file = io.open(path, 'r') -- open the existing __startup.lua
        if file then contents = file:read('*a') or '';  file:close() end

        local s, e = startupBlockStart:gsub('([%-%.%+%[%]%(%)%$%^%%%?%*])', '%%%1'), startupBlockEnd:gsub('([%-%.%+%[%]%(%)%$%^%%%?%*])', '%%%1') -- trust me bro
        local newContents = contents:gsub('%s*'..s..'.-'..e..'%s*', '\n')  -- remove e,s and anything in between, from contents, leaving newContents

        if startWithReaper==1 and namedCmd then  -- then add the stuff
          if newContents ~= '' and newContents:sub(-1) ~= '\n' then newContents = newContents .. '\n' end -- not aggregating aggravating line breaks
          newContents = newContents..startupBlockStart..'\n'..'reaper.Main_OnCommand(reaper.NamedCommandLookup("_'..namedCmd..'"), 0)\n'..startupBlockEnd..'\n'
        end

        local writeFile = io.open(path, 'w')
        if writeFile then writeFile:write(newContents); writeFile:close() end -- write and close
      end
    }
    El:rect{parent=setScript, x=0, y=12, flow=true, w=120, h=26, text={style=2, align=6, str='custom color track panel strength', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    colStrKnob, colStrReadout = El:sweepIndicatorKnob{parent=setScript, x=4, y=0, circleSize=26, flow=true, value=customColStrength, valMin=0, valMax=100, decimals=0,
      colOutline={82,82,82}, colBG={38,38,38}, colSweep={181,181,181}, startAngleOffs=10, endAngleOffs=10, dragGearing=0.5, text={style=2, str=''},
      readout={x=4, y=2, w=46, h=22, units={units='%', style=2, col={120,120,120}}, flow=true, ignoreParentClippedHidden=true} }
      
    local ccPaletteCols = {{105,137,137},{129,137,137},{168,168,168},{19,189,153},{51,152,135},{184,143,63},{187,156,148},{134,94,82},{130,59,42}}
    local customColPalette = El:rect{parent=setScript, x=4, y=4, flow=true, w=196, h=12, interactive=false,
      valueDependantOf = {colStrKnob, colStrReadout}, fetchProjectCols=true,
        onArrange = function(self)
          if self.fetchProjectCols==true then -- get up to nine project custom colours and use them instead of ccPaletteCols
            local thisProjectCols = {}
            for _, rtnCol in ipairs(getUniqueCustomCols(9)) do -- only the first nine unique colors
              local r,g,b = minCustomColLum(rtnCol[1], rtnCol[2], rtnCol[3]) -- hit it with the luminance processing
              table.insert(thisProjectCols, {r,g,b})
            end
            if #thisProjectCols > 0 then
              for i = 1, #thisProjectCols do -- #thisProjectCols might be less than nine
                ccPaletteCols[i] = thisProjectCols[i] -- replace one of ccPaletteCols with this projectCol
              end
            end 
            self.fetchProjectCols = nil
          end 
        end,
      onValueChange = function(self)
        for i, child in ipairs(self.children) do child:onValueChange() end
      end
      }
    
    for i,v in ipairs(ccPaletteCols) do
      El:rect{parent=customColPalette, x=1, y=0, flow=true, w=20, h=12, col={255,0,0}, interactive=false, instance=i, needsOnValueChange=true,
        onArrange = function(self)
          if self.needsOnValueChange==true then  -- hack to get inital settings
            self:onValueChange() 
            self.needsOnValueChange = nil
          end
        end,
        onValueChange = function(self)
          self.col = compositeCols(scriptBGcol, ccPaletteCols[i], (customColStrength.value*0.01)) 
        end
        }
    end
    
    El:rect{parent=setScript, x=0, y=12, flow=true, w=120, h=26, text={style=2, align=6, str='lighten dark custom colors if below', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    colLumKnob, colLumReadout = El:sweepIndicatorKnob{parent=setScript, x=4, y=0, circleSize=26, flow=true, value=minimumCustomColLum, valMin=0, valMax=100, decimals=0,
      colOutline={82,82,82}, colBG={38,38,38}, colSweep={181,181,181}, startAngleOffs=10, endAngleOffs=10, dragGearing=0.5, text={style=2, str=''},
      readout={x=4, y=2, w=46, h=22, units={units='%', style=2, col={120,120,120}}, flow=true, ignoreParentClippedHidden=true} }
    
    local lumPaletteCols = {{1,8,6},{5,51,41},{10,102,83},{15,153,124},{21,204,165},{25,255,206},{128,255,227},{204,255,244},{247,255,253}}
    local customColLumPalette = El:rect{parent=setScript, x=4, y=4, flow=true, w=196, h=12, interactive=false,
      valueDependantOf = {colLumKnob, colLumReadout},
      onValueChange = function(self)
        for i, child in ipairs(self.children) do child:onValueChange() end
      end
      }
    
    for i,v in ipairs(lumPaletteCols) do
      El:rect{parent=customColLumPalette, x=1, y=0, flow=true, w=20, h=12, col={255,0,0}, interactive=false, instance=i, needsOnValueChange=true,
        onArrange = function(self)
          if self.needsOnValueChange==true then  -- hack to get inital settings
            self:onValueChange() 
            self.needsOnValueChange = nil
          end
        end,
        onValueChange = function(self)
          local r,g,b = lumPaletteCols[i][1], lumPaletteCols[i][2], lumPaletteCols[i][3]
          local currentLum = luminanceFromRGB(r,g,b) 
          local targetLum = minimumCustomColLum.value*2.55
          if currentLum < targetLum then r,g,b = luminanceToRGB(v[1],v[2],v[3], targetLum) end
          self.col = {r,g,b}
        end
        }
    end
    
    El:rect{parent=setScript, x=0, y=12, flow=true, w=150, h=26, text={style=2, align=6, str='use the custom Color Picker script', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    El:toggleValueButton{parent=setScript, x=4, y=3, flow=true, w=32, h=20, img='switch',
      getValue = function(self) return useExtPicker end,
      onToggle = function(self, currentValue) if currentValue==1 then useExtPicker=0 else useExtPicker=1 end end
    }

    El:rect{parent=setScript, x=0, y=12, flow=true, w=150, h=26, text={style=2, align=6, str='background brightness of this script', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    scriptBGbrightnessReadout = El:readout{parent=setScript, x=4, y=2, w=46, h=22, flow=true, col={38,38,38}, 
      value=scriptBGbrightness, valMin=0, valMax=100, decimals = 0, units={units='%', style=2, col={120,120,120}}, 
      text={style=2, align=6, str='', col={181,181,181}}, ignoreParentClippedHidden = true } 
      
    El:rect{parent=setScript, x=0, y=10, flow=true, w=120, h=26, text={style=2, align=6, str='ToolTip delay', col=textCol, wrap=true}, col={0,100,40,0}, interactive=false}
    toolTipDelayKnob, toolTipDelayReadout = El:sweepIndicatorKnob{parent=setScript, x=4, y=0, circleSize=26, flow=true, value=toolTipDelay, valMin=0, valMax=2, decimals=1,
      colOutline={82,82,82}, colBG={38,38,38}, colSweep={181,181,181}, startAngleOffs=10, endAngleOffs=10, dragGearing=0.02, mouseWheelGearing=0.1, text={style=2, str=''},
      readout={x=4, y=2, w=46, h=22, units={units='s', style=2, col={120,120,120}}, flow=true, ignoreParentClippedHidden=true} }
      
    scriptBGcolWatcher = El:rect{parent=setScript, w=0, h=0, interactive=false, valueDependantOf={scriptBGbrightnessReadout},
      onValueChange = function(self)
        scriptBGcol = {51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100)}
        doPopulate = true
      end
      }
    

    settingsPage.scrollbarEl = El:scrollbar{parent=settingsPage, x=-24, y=-10, w=14, wheelGearing=10, drawBlock=drawBlockIndex.scrollbar, boundElCandidate=true} -- has the scrollbar block all to itself
    settingsPage.mouseWheel = function(self, wheel_amt)
      if self.scrollbarEl and self.scrollbarEl.bar then self.scrollbarEl.bar:mouseWheel(wheel_amt) end -- parent page pass wheel stuff to the scrollbar
    end
    
  end
  
  
  
  -- populate toolbar
  
  toolbarTextCol = {180,180,180}
  toolbarBg = El:rect{parent=canvas, drawBlock=drawBlockIndex.toolbar, col=scriptBGcol, x=0, y=0, h=rulerHeight or 50, r={toEdge, canvas, 'right', 1}, interactive = false, excludeFromDirtyZone=true,
    onArrange = function(self) drawBlockBoundsEls[drawBlockIndex.toolbar] = self end}
  toolbarButtonsBg = El:rect{parent=toolbarBg, col=scriptBGcol, h=rulerHeight or 50, w=-28, r={toEdge, toolbarBg, 'right', 1}, interactive = false, innerPadding=2, excludeFromDirtyZone=true }
  
  pageDrop = El:dropDown{parent=toolbarButtonsBg, x=0, y=-37, w=30, h=30, img='hamburger', imgOpen='hamburger_open', iType=3, readout=false, t={toEdge, toolbarButtonsBg, 'parentBottom', 1}, value=activePage, iconW=30,
    values = {
      {title='sends', value='Graphical Sends', icon='icon_send'},
      {title='folders', value='Graphical Folders', icon='icon_folder'},
      {title='notes', value='Any Notes', icon='icon_text'},
      {title='paint', value='Paint Box', icon='icon_bigBrush'},
      {title='settings', value='Settings', icon='icon_settings'}
      },
    dropStyle = dropStyle_1, 
    onChange = function(index, value, self)
      self.selectedIndex = index
      for i, entry in ipairs(self.values) do
        if entry.value == self.options[index] then
          activePage.value = entry.title
          break 
        end
      end
      if self.dropDownMenu then self.dropDownMenu:onValueChange() end
      if eyedropper and eyedropper.armed then eyedropper.cancel() end -- don't carry an armed eyedropper onto another page
      doPopulate = true
    end
  }
  
  dockButton = El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, flow=true, w=30, h=30, img='toolbar_dock', toolTip='Dock script',
    getValue = function(self) return (gfx.dock(-1)&1) end,
    onToggle = function(self, currentValue)
      if currentValue==0 then gfx.dock(513) else gfx.dock(0) end
      doPopulate = true
    end
  }
  
  if page == 'sends' or nil then
  
    msrContainer = El:rect{parent=toolbarButtonsBg, x=4, y=0, flow=true, h=30, w=74, interactive=false }
    msrMaster = El:toggleValueButton{parent=msrContainer, x=0, y=0, w=74, h=30, img='msr_master', toolTip='Show Master/Parent sends',
      getValue = function(self) return msr.showMaster end,
      onToggle = function(self, currentValue)
        if currentValue==1 then msr.showMaster = 0 else msr.showMaster = 1 end
        doPopulate = true
      end
    }
    msrSend = El:toggleValueButton{parent=msrContainer, x=10, y=10, w=64, h=20, img='msr_send', toolTip='Show Sends',
      getValue = function(self) return msr.showSend end,
      onToggle = function(self, currentValue)
        if currentValue==1 then msr.showSend = 0 else msr.showSend = 1 end
        doPopulate = true
      end
    }
    msrReceive = El:toggleValueButton{parent=msrContainer, x=20, y=20, w=54, h=10, img='msr_receive', toolTip='Show Receives',
      getValue = function(self) return msr.showReceive end,
      onToggle = function(self, currentValue)
        if currentValue==1 then msr.showReceive = 0 else msr.showReceive = 1 end
        doPopulate = true
      end
    }
    
    if toolbarCablePreviews and toolbarCablePreviews==1 then
      msrSamplesContainer = El:rect{parent=toolbarButtonsBg, x=2, y=0, h=30, w=74, flow=true}
      El:cableChunk{parent = msrSamplesContainer, x=0, y=1, h=8, w=-2, interactive = false, r={toEdge, msrSamplesContainer, 'right', 1},
        img=cableStyles[cableStyleAssign['master']].prefix..'h', maskedCol=cableCols.master, tile=cableStyles[cableStyleAssign['master']].tile}
      El:cableChunk{parent = msrSamplesContainer, x=0, y=11, h=8, w=-2, interactive = false, r={toEdge, msrSamplesContainer, 'right', 1},
        img=cableStyles[cableStyleAssign['send']].prefix..'h', maskedCol=cableCols.send, tile=cableStyles[cableStyleAssign['send']].tile}
      El:cableChunk{parent = msrSamplesContainer, x=0, y=21, h=8, w=-2, interactive = false, r={toEdge, msrSamplesContainer, 'right', 1},
        img=cableStyles[cableStyleAssign['receive']].prefix..'h', maskedCol=cableCols.receive, tile=cableStyles[cableStyleAssign['receive']].tile}
    end
    
    linksButton = El:toggleValueButton{parent=toolbarButtonsBg, x=2, y=0, flow=true, w=30, h=30, img='links', toolTip='Show patching shorcuts',
      getValue = function(self) return showLinks end,
      onToggle = function(self, currentValue)
        if currentValue==0 then showLinks=1 else showLinks=0 end
        doPopulate = true
      end
    }
  
  elseif page == 'folders' then -- folder toolbar
  
    El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, w=30, h=30, flow=true, img='folder_zeroIndent', toolTip='Remove theme folder indent', 
      getValue = function(self) return folderZeroIndent end,
      onToggle = function(self, currentValue)
        if string.sub(themeTitle,1,11)=='Default_7.0' then
          if self.paramIdx == nil then self.paramIdx = paramIdxGet('TCP Folder Indent') end  
          local _, _, value, defValue = reaper.ThemeLayout_GetParameter(self.paramIdx)
          if currentValue==0 then  folderZeroIndent=1;  paramSet(self.paramIdx,0)
          else  folderZeroIndent=0 ; paramSet(self.paramIdx,defValue)
          end 
        else -- else not Default 7.0 theme, less stuff will work
          local v = reaper.ShowMessageBox('The functionality of this button is a feature of the Default 7.0 Theme, it is not available with "'..themeTitle..'.ReaperTheme" .\n\nSwitch to the Default 7.0 Theme?', 'Wrong theme in use', 1)
          if v==1 then switchTheme('Default_7.0.ReaperTheme') end
        end
      end
    }
    
    El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, flow=true, w=30, h=30, img='show_pinned', toolTip='Use track pinning',
      getValue = function(self) return 1-reaper.GetToggleCommandStateEx(0, 43573) end,
      onToggle = function(self, currentValue)
        reaper.Main_OnCommandEx(43573,0,0)
        populate('folders')
        doReaperGetOnMouseUp = true
      end
    }
    
    El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, flow=true, w=30, h=30, img='show_hidden', toolTip='Show hidden tracks',
      getValue = function(self) return reaper.GetToggleCommandStateEx(0, 43574) end,
      onToggle = function(self, currentValue)
        reaper.Main_OnCommandEx(43574,0,0)
        populate('folders')
        doReaperGetOnMouseUp = true
      end
    }
    
    El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, flow=true, w=30, h=30, img='toolbar_color_env', toolTip='Use envelope colors',
      getValue = function(self) return folderColEnvs end,
      onToggle = function(self, currentValue)
        if currentValue==1 then folderColEnvs = 0 else folderColEnvs = 1 end
      end
    }
    
  
  elseif page == 'notes' then -- notes toolbar
  
    local toolbarDropStyle = {
              h=30, text={style=3}, margin=8, col={50,90,50,0}, bgImg='dropdownBg',
              odd = {col=baseOdd, hoverCol=bumpCol(baseOdd, hoverBump), text={style=2, col=bumpCol(baseOdd, textBump)}, hoverText={style=3, col=bumpCol(baseOdd, hoverTextBump)}},
              even = {col=baseEven, hoverCol=bumpCol(baseEven, hoverBump), text={style=2, col=bumpCol(baseEven, textBump)}, hoverText={style=3, col=bumpCol(baseEven, hoverTextBump)}},
              sel = {col=baseSel, hoverCol=bumpCol(baseSel, hoverBump), text={style=3, col=bumpCol(baseSel, selTextBump)}, hoverText={style=3, col=bumpCol(baseSel, hoverTextBump)}} 
              }
    
    notesTypeDropdown = El:dropDown{parent=toolbarButtonsBg, x=2, y=2, flow=true, w=68, h=26, text={col={149,158,158}}, toolTip='Notes type', img='dropDown_toolbar',
      values=noteTypes, value=noteType, selectedIndex=noteType.value, dropStyle = toolbarDropStyle,
      onChange=function(index, value, self)
        noteType.value = index
        self.selectedIndex = index
        doPopulate = true
      end
    }
    
    El:toggleValueButton{parent=toolbarButtonsBg, x=2, y=-2, w=30, h=30, flow=true, img='paragraph', toolTip='Show new lines as paragraphs', 
      getValue = function(self) return notesParagraph end,
      onToggle = function(self, currentValue)
        if currentValue==0 then notesParagraph=1 else notesParagraph=0 end
        doPopulate = true
      end
    }
    
    local textSizeBg = El:rect{parent=toolbarButtonsBg, x=0, y=0, w=44, h=30, flow=true, interactive=false, col={255,0,0,0}}
    El:rect{parent=textSizeBg, x=0, y=0, w=30, h=30, img='text_size', interactive=false }
    textSizeUp = El:button{parent=textSizeBg, x=26, y=0, w=18, h=14, img='spinner_up', 
          onReaperChange = function(self)
            if noteSize.value >= #noteSizes then
              if self.img ~= 'spinner_up_empty' then self.img, self.imgIdx = 'spinner_up_empty', nil end
            else
              if self.img ~= 'spinner_up' then self.img, self.imgIdx = 'spinner_up', nil end
            end
          end,
          onMouseDown = function(self)
            if noteSize.value < #noteSizes then
              noteSize.value = noteSize.value + 1
              doPopulate = true
            end
          end
        } 
        
    textSizeDown = El:button{parent=textSizeBg, x=26, y=16, w=18, h=14, img='spinner_down', 
          onReaperChange = function(self)
            if noteSize.value <= 1 then
              if self.img ~= 'spinner_down_empty' then self.img, self.imgIdx = 'spinner_down_empty', nil end
            else
              if self.img ~= 'spinner_down' then self.img, self.imgIdx = 'spinner_down', nil end
            end
          end,
          onMouseDown = function(self)
            if noteSize.value > 1 then
              noteSize.value = noteSize.value - 1
              doPopulate = true
            end
          end
        } 
    
    El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, w=30, h=30, flow=true, img='toolbar_color_text', toolTip='Use custom colors for text', 
      getValue = function(self) return notesColText end,
      onToggle = function(self, currentValue)
        if currentValue==0 then notesColText=1 else notesColText=0 end
        doPopulate = true
      end
    }
    
    local notesStyleDropStyle = {
              h=30, text={style=3}, margin=8, col={50,90,50,0}, bgImg='dropdownBg',
              row1 = {col={0,0,0}, hoverCol={30,30,30}, text={style=2, col={255,255,255}}, hoverText={style=3, col={255,255,255}}},              
              row1sel = {col={0,0,0}, hoverCol={30,30,30}, text={style=3, col={255,255,255}}, hoverText={style=3, col=bumpCol(baseOdd, hoverTextBump)}},
              row2 = {col=scriptBGcol, hoverCol=scriptBGcol, text={style=2, col={255,255,255,220}}, hoverText={style=3, col={255,255,255,255}}},
              row2sel = {col=scriptBGcol, hoverCol=scriptBGcol, text={style=3, col={255,255,255,220}}, hoverText={style=3, col={255,255,255,255}}},
              row3 = {col={237,237,237}, hoverCol={237,237,237}, text={style=2, col={0,0,0,180}}, hoverText={style=3, col={0,0,0,140}}},
              row3sel = {col={237,237,237}, hoverCol={237,237,237}, text={style=3, col={0,0,0,180}}, hoverText={style=3, col={0,0,0,140}}},
              row4 = {col={255,255,255}, hoverCol={255,255,255}, text={style=2, col={0,0,0}}, hoverText={style=3, col={0,0,0}}},
              row4sel = {col={255,255,255}, hoverCol={255,255,255}, text={style=3, col={0,0,0}}, hoverText={style=3, col={30,30,30}}},
              odd = toolbarDropStyle.odd,
              even = toolbarDropStyle.even,
              sel = toolbarDropStyle.sel
              }
    
    notesStyleDropdown = El:dropDown{parent=toolbarButtonsBg, x=2, y=2, flow=true, w=64, h=26, text={col={149,158,158}}, toolTip='Visual Style', img='dropDown_toolbar',
      values=noteStyles, value=noteStyle, selectedIndex=noteStyle.value, dropStyle = notesStyleDropStyle,
      onChange=function(index, value, self)
        noteStyle.value = index
        self.selectedIndex = index
        doPopulate = true
      end
    }
    
  elseif page == 'paint' then -- paint box toolbar
 
    local swatchSizeSpinner = El:rect{parent=toolbarButtonsBg, x=2, y=0, w=66, h=30, flow=true, col={140,0,255,150} }
      El:rect{parent=swatchSizeSpinner, x=0, y=0, flow=true, w=66, h=14, interactive=false, text={style=1, align=6, str='Swatch Size', col=toolbarTextCol, wrap=true}, col=scriptBGcol}
    El:spinner{parent=swatchSizeSpinner, flow=true, x=0, w=30, buttonW=18, h=16, valMin=1, valMax=#swatchSizes, value=swatchSize,
        displayStr = function(v) return swatchSizes[v].name end,
        onChange = function() doPopulate = true end }
    
    El:toggleValueButton{parent=toolbarButtonsBg, x=0, y=0, flow=true, w=30, h=30, img='gradient', toolTip='Show gradient column',
        getValue = function(self) return showGradientColumn end,
        onToggle = function(self, currentValue)
          if currentValue==1 then showGradientColumn = 0 else showGradientColumn = 1 end
          doPopulate = true
        end
      }
    
  else
  
    -- settings toolbar
    local vBox = El:rect{parent=toolbarButtonsBg, x=2, y=0, flow=true, w=120, h=30, col={0,100,40,0}, interactive=false} -- title
    El:rect{parent=vBox, w=120, h=12, text={style=2, align=3, str='WT Graphical Annex', col={150,150,150}}, col={0,100,40,0}, interactive=false, ignoreParentClippedHidden=true} -- title
    El:rect{parent=vBox, y=12, w=160, h=18, text={style=4, align=4, str='v'..sVersion, col={150,150,150}}, col={0,100,40,0}, interactive=false, ignoreParentClippedHidden=true} -- title
        
    
  end 
  
  closeBtnBg = El:rect{parent=toolbarBg, col=scriptBGcol, x=-28, h=0, w=28, l={toEdge, toolbarBg, 'right', 1}, b={toEdge, toolbarButtonsBg, 'bottom', 1}, interactive = false, excludeFromDirtyZone=true}  
  closeButton = El:button{parent=closeBtnBg, x=0, y=2, w=18, h=18, img='close', toolTip='Close WT Graphical Sends',
    onMouseDown = function(self) Quit() end
  }
  
  doArrange = true
  justPopulated = true -- populate just rebuilt every element, this tells draw that everything needs drawing for the first time

end -- end populate page


  
--------- RUNLOOP ----------

function addTimer(self,index,time) 
  if Timers == nil then Timers = {} end
  if Timers[index] == nil then
    if self.Timers == nil then self.Timers = {} end
    self.Timers[index] = nowTime + time
    Timers[index] = self 
    return true
  end
end

function removeTimer(self,index)
  if self.Timers and self.Timers[index] and Timers[index] then
    self.Timers[index], Timers[index] = nil, nil
  end
end

clickWatches = {} -- an element can add or remove a function from this table to be run on every mouse down, like the armed eyedropper looking for prey
function addClickWatch(key, fn) clickWatches[key] = fn end
function removeClickWatch(key) clickWatches[key] = nil end


function addClickAwayCheck(element)
  if clickAwayWatches==nil then clickAwayWatches = {} end
  table.insert(clickAwayWatches, element)
end

function removeClickAwayCheck(element)
  for i = #clickAwayWatches, 1, -1 do
    if clickAwayWatches[i] == element then
      table.remove(clickAwayWatches, i)
      break
    end
  end
end

pendingActions = {} -- a table of onCommand IDs, or entire functions, to be fired next time we're outside the runloop input handling, so focus can leave
function deferAction(cmd, proj) -- add this onCommand ID or funciton to the pendingAction table
  if type(cmd)=='function' then pendingActions[#pendingActions+1] = {fn=cmd}
  else pendingActions[#pendingActions+1] = {cmd=cmd, proj=proj or 0 }
  end
end

function deferActionForOneItem(item, cmd) -- run a command with only this item selected, then put the selection back. Deferred like any command that opens a window, so focus can leave
  deferAction(function()
    local savedSelection = {}  -- going to save the item selection
    for i = 0, reaper.CountMediaItems(0) - 1 do
      local thisItem = reaper.GetMediaItem(0, i)
      if reaper.IsMediaItemSelected(thisItem) then table.insert(savedSelection, thisItem) end
    end
    reaper.SelectAllMediaItems(0, false) -- deselect all items
    reaper.SetMediaItemSelected(item, true) -- select just this item
    reaper.Main_OnCommandEx(cmd, 0, 0) -- do the doings
    for i, savedItem in ipairs(savedSelection) do reaper.SetMediaItemSelected(savedItem, true) end -- revert the selection
  end)
end



scrollWatch = {}

local function readProjArrange() -- Reaper's arrange view scroll offset, unpinned height and pinned height, and the arrange view height, in script pixels (Reaper reports points on OSX, pixels on Windows where pixelScale is 1)
  scrollWatch.yoffs = reaper.GetSetProjectInfo(0, 'ARRANGE_PROJECT_YOFFS', 0, false) * pixelScale
  scrollWatch.projH = reaper.GetSetProjectInfo(0, 'ARRANGE_PROJECT_H', 0, false) * pixelScale
  scrollWatch.pinnedH = reaper.GetSetProjectInfo(0, 'ARRANGE_PROJECT_PINNED_H', 0, false) * pixelScale
  scrollWatch.arrangeH = reaper.GetSetProjectInfo(0, 'ARRANGE_H', 0, false) * pixelScale -- ARRANGE_PROJECT_PINNED_H caps at this
end

local function measureT(container) -- T is the client-space y of the top of Reaper's arrange area. Only valid when strip contentYs are settled.
  for i = 0, reaper.CountTracks(0) - 1 do -- the first scrolling normal track; usually the very first track
    local track = reaper.GetTrack(0, i)
    local strip = container.stripByTrack[track]
    if strip and strip.contentY then -- contentY is nil for pinned and hidden strips (accumulateTrackContentYs), on every page
      local screenY = getTrackScreenY(track)
      if screenY then return screenY - strip.contentY + scrollWatch.yoffs - scrollWatch.pinnedH end
    end
  end
  return nil
end

function setScrollYFromReaper(container) -- arrange scrollY from Reaper's scroll offset and the cached T, set doComposite if its changed.
  if not (container and container.stripByTrack) then return end
  if container ~= scrollWatch.container then scrollWatch.container, scrollWatch.T = container, nil end -- repopulated, T needs measuring again
  if not scrollWatch.yoffs then readProjArrange() end
  if not scrollWatch.T then scrollWatch.T = measureT(container) end -- first arrange after populate: contentYs were just accumulated, so they're current
  if not scrollWatch.T then return end
  local newScrollY = scrollWatch.T + scrollWatch.pinnedH - scrollWatch.yoffs - (container.arrY or 0)
  if newScrollY ~= container.scrollY then
    container.scrollY = newScrollY
    doComposite = true
  end
end

local function cappedPinnedHeightSum() -- pinned height is capped to the arrange height, but heights can still be changing within it so the ARRANGE_PROJECT_PINNED_H can't be used, need to add 'em up
  local container = trackContainer
  if not (container and container.stripByTrack) then return nil end
  if container ~= scrollWatch.pinnedContainer then
    scrollWatch.pinnedContainer, scrollWatch.pinnedTracks = container, {}
    if reaper.GetToggleCommandStateEx(0, 43573)==0 then -- pinning is actually on
      local masterTrack = reaper.GetMasterTrack(0)
      local masterStrip = container.stripByTrack[masterTrack]
      if masterStrip and (masterStrip.B_TCPPIN or 0) > 0 then table.insert(scrollWatch.pinnedTracks, masterTrack) end
      for i = 0, reaper.CountTracks(0) - 1 do
        local track = reaper.GetTrack(0, i)
        local strip = container.stripByTrack[track]
        if strip and (strip.B_TCPPIN or 0) > 0 then table.insert(scrollWatch.pinnedTracks, track) end
      end
    end
  end
  local sum=0
  for _, track in ipairs(scrollWatch.pinnedTracks) do
    if reaper.ValidatePtr(track, 'MediaTrack*') then sum = sum + trackTotalH(track) end
    if sum >= scrollWatch.pinnedH then break end -- ignore the offscreen stuff
  end
  return sum
end

local function endHeightResize() -- activelyResizingH is over, clear all the stuff
  activelyResizingH, resizeBand, resizeInitialYHs = nil, nil, nil
  gfx.setimgdim(buffIdx.resizeBand, 0, 0)
  dirtyZoneTheWholeBlock(trackContainer.drawBlock) -- draw everything
  doArrange = true
  trackContainer.heightsChangedCount = (trackContainer.heightsChangedCount or 0)+1
end

local function heightChangedCheck()

  local heightChanged, pinnedHeightChanged = nil, false
  local bandTop, bandInitialBottom, bandHeightDelta
  if trackContainer and trackContainer.stripByTrack then
    local showPinnedTracks = 1-reaper.GetToggleCommandStateEx(0, 43573)
    local function displayPropsChanged(track, strip)
      local changed = false
      local livePin = reaper.GetMediaTrackInfo_Value(track, "B_TCPPIN")
      if strip.B_TCPPIN ~= livePin then strip.B_TCPPIN = livePin; changed = true end
      local liveHidden = reaper.GetMediaTrackInfo_Value(track, "B_SHOWINTCP")
      if strip.B_SHOWINTCP ~= liveHidden then strip.B_SHOWINTCP = liveHidden; changed = true end
      local liveSpacer = reaper.GetMediaTrackInfo_Value(track, "I_SPACER")
      if strip.I_SPACER ~= liveSpacer then strip.I_SPACER = liveSpacer; changed = true end
      return changed
    end
    local function checkStripHeight(track, strip) -- compare a strip with its track's height; pinned changes just re-arrange, scrolling changes build the 3-slice band
      local tcp_h = trackTotalH(track)
      if showPinnedTracks==1 and (strip.B_TCPPIN or 0)>0 then -- ...on a pinned track
        if tcp_h ~= strip.scaledH then pinnedHeightChanged = true end
      elseif strip.contentY then -- ...on a scrolling track
        if tcp_h ~= strip.scaledH then heightChanged = true end
        local g = resizeInitialYHs and resizeInitialYHs[track]
        local oldY, oldH = (g and g.contentY) or strip.contentY, (g and g.scaledH) or strip.scaledH
        local d = tcp_h - oldH
        if math.abs(d) > 0.5 then -- attn pixel rounding on OSX
          if not bandTop or oldY<bandTop then bandTop=oldY end -- increment bandTop to be the smallest oldY of all the heightChanged tracks...
          local thisInitialBottom = oldY + oldH
          if not bandInitialBottom or thisInitialBottom>bandInitialBottom then bandInitialBottom=thisInitialBottom end -- ... and the biggest initial bottom
          bandHeightDelta = (bandHeightDelta or 0)+d -- the total amount of h that all the tracks have changed by
        end
      end
    end
    if reaper.GetMasterTrackVisibility()&1~=0 then
      local masterTrack = reaper.GetMasterTrack(0)
      local masterStrip = trackContainer.stripByTrack[masterTrack]
      if masterStrip and masterStrip.scaledH then
        if displayPropsChanged(masterTrack, masterStrip) then doPopulate = true end -- master pin/hidden/spacer changed
        checkStripHeight(masterTrack, masterStrip)
      end
    end
    for i = 0, reaper.CountTracks(0) - 1 do
      local track = reaper.GetTrack(0, i)
      local strip = trackContainer.stripByTrack[track]
      if strip and strip.scaledH then
        if displayPropsChanged(track, strip) then doPopulate = true end -- pin/hidden/spacer changed
        checkStripHeight(track, strip)
      end
    end
  end

  if (heightChanged == true or pinnedHeightChanged) and floatPanelAnchor and floatPanelAnchor.offStage~=true then floatPanelAnchor:setOffStage(true) end

  if doPopulate == true then heightChanged = nil end -- don't bother with height stuff, this is all getting repopulated anyway

  if heightChanged == true then
    if currentPageIsScrollBuffer then -- this page uses the "scrolling buffer plus pinned buffer" setup
      if bandTop then

        if not activelyResizingH then -- its not already happening, so this is the start. Establish up all the initial conditions and set activelyResizingH = true
          local w, h = gfx.getimgdim(trackContainer.drawBlock)
          if w>0 and h>0 then
            activelyResizingH = true
            buildResizeInitialYHs() -- the function in 3-SLICE BUFFER RESIZING that makes a track-indexed table of all the inital contentY and scaledH when the activelyResizingH started
            resizeInitialYHs.initialH = blockBufferH(trackContainer.drawBlock) -- also store total height
          else -- buffer was zero dimension, fall back to the old full re-arrange and shout
            dirtyZoneTheWholeBlock(trackContainer.drawBlock)
            msg('buffer was zero dimension, but you thought you had fixed this')
            doArrange = true
          end
        end

        if activelyResizingH then -- its already happening, update the band and composite
          resizeBand = {bandTop=bandTop, bandInitialBottom=bandInitialBottom, bandNewBottom=bandInitialBottom+bandHeightDelta, initialH=resizeInitialYHs.initialH,
                        bandH=toNearestPixel((bandInitialBottom+bandHeightDelta)-bandTop)}
          doComposite, doArrange = true, true
        end

      end

    else -- else not folders page
      doPopulate = true
    end
    heightChanged = nil

  elseif activelyResizingH and trackContainer then -- you checked for height change but it had not, consider the activelyResizingH to be over, clear all the stuff.
    endHeightResize()
  end

  if pinnedHeightChanged then
    doComposite, doArrange = true, true
    if pinnedTrackContainer then pinnedTrackContainer.heightsChangedCount = (pinnedTrackContainer.heightsChangedCount or 0)+1 end
  end

end

local function scrollWatchCheck() -- careful, this is the bit that runs all the time

  local oldYoffs, oldProjH, oldPinnedH, oldPinnedEnd = scrollWatch.yoffs, scrollWatch.projH, scrollWatch.pinnedH, scrollWatch.pinnedEnd
  readProjArrange() -- fills scrollWatch.yoffs/projH/pinnedH/arrangeH with GetSetProjectInfo ARRANGE_PROJECT_YOFFS / ARRANGE_PROJECT_H / ARRANGE_PROJECT_PINNED_H / ARRANGE_H
  if scrollWatch.pinnedH >= scrollWatch.arrangeH - pixelScale then scrollWatch.pinnedEnd = cappedPinnedHeightSum() -- the 'pinned area is so big it goes offscreen' case
  else scrollWatch.pinnedEnd = nil end
  local scrolled = scrollWatch.yoffs ~= oldYoffs or scrollWatch.pinnedH ~= oldPinnedH or scrollWatch.pinnedEnd ~= oldPinnedEnd 
  local heightsChanged = scrollWatch.projH ~= oldProjH or scrollWatch.pinnedH ~= oldPinnedH or scrollWatch.pinnedEnd ~= oldPinnedEnd
  local oldHeightsChanged = scrollWatch.heightsChanged
  scrollWatch.heightsChanged = heightsChanged

  if heightsChanged or oldHeightsChanged then heightChangedCheck()
  elseif activelyResizingH and trackContainer then endHeightResize() -- anti-stutter: no height changed for two frames, the resize is over
  end

  if not (trackContainer and trackContainer.stripByTrack) then return end
  if trackContainer ~= scrollWatch.container then scrollWatch.container, scrollWatch.T = trackContainer, nil end -- probably just repopulated, T needs measuring again

  if not oldHeightsChanged and not heightsChanged and not activelyResizingH then
    local T = measureT(trackContainer)
    if T and T ~= scrollWatch.T then scrollWatch.T, scrolled = T, true end
  end

  if scrolled then
    if floatPanelAnchor and floatPanelAnchor.offStage~=true then floatPanelAnchor:setOffStage(true) end
    if scrollWatch.T then setScrollYFromReaper(trackContainer) end
    doComposite, doArrange = true, true
  end
end



function runloop()

  c=gfx.getchar()
  isCap = gfx.mouse_cap&1
  if gfx.mouse_cap&2>0 then isCap = 2 end

  if #pendingActions > 0 then -- increment the pendingAction table, firing off onCommand IDs, or entire functions, before input handling starts demanding focus
    local queued = pendingActions; pendingActions = {} -- make a local copy to increment, then clear the original now ...in case stuff gets messy
    for _, a in ipairs(queued) do
      if a.fn then a.fn() else reaper.Main_OnCommandEx(a.cmd, 0, a.proj) end
    end
  end

  if extPickerOnOK then -- a custom colPicker is up
    local result = reaper.GetExtState(extPickerSection, 'result') -- the colPicker writes its result here
    if result ~= '' then
      local onOK, col = extPickerOnOK, tonumber(result)
      if col then onOK(col) end
      reaper.DeleteExtState(extPickerSection, 'result', false)
      extPickerOnOK = nil
      if reaper.HasExtState(extPickerSection, 'userPalette') then -- take back the User Palette
        userPaletteCols = strToCols(reaper.GetExtState(extPickerSection, 'userPalette'))
        reaper.DeleteExtState(extPickerSection, 'userPalette', false)
      end
      palettes, doPopulate = nil, true  -- colPicker might have interfered with the palettes
    end
  end

  if gfx.mouse_x ~= mouseXold or gfx.mouse_y ~= mouseYold or (firstClick ~= nil and last_click_time ~= nil and last_click_time+.25 < nowTime) then
    firstClick = nil
  end
  
  if gfx.mouse_x ~= mouseXold or gfx.mouse_y ~= mouseYold or isCap ~= mouseCapOld or gfx.mouse_wheel ~= 0 then

    isMouseMoving = true
    for _,drawBlock in pairs(els) do for j,k in pairs(drawBlock) do if k.onMouseMove then k:onMouseMove() end end end
    local wheel_amt = 0
    if gfx.mouse_wheel ~= 0 then
      mouseWheelAccum = mouseWheelAccum + gfx.mouse_wheel
      gfx.mouse_wheel = 0
      wheel_amt = math.floor(mouseWheelAccum / 120 + 0.5)
      if wheel_amt ~= 0 then mouseWheelAccum = 0 end
    end
    
    local hit = nil
    if els ~= nil then
      for db, drawBlock in eachDrawBlockInOrder() do -- iterates the drawBlocks in order, tolerates any that are missing
      for j,k in pairs(drawBlock) do
        local scrollY = 0
        if k.scrollParentY then scrollY = k.scrollParentY.scrollY end

        local x, y, w, h = k.arrX or k.x or 0, (k.arrY or k.y or 0) + scrollY, k.arrW or k.w or 0, k.arrH or k.h or 0
        if k.interactive~=false and k.offStage~=true and k.parentClippedHidden~=true
            and gfx.mouse_x > x and gfx.mouse_x < x+w 
            and gfx.mouse_y > y and gfx.mouse_y < y+h then
          hit = k
        end
      end
      end
    end
    
    if isCap == 0 or mouseCapOld == 0 then
      if activeMouseElement ~= nil and activeMouseElement ~= hit then
        activeMouseElement:mouseAway() -- activeMouseElement is wrong element. Run that element's mouseAway, then fix.
        if activeMouseElement.children then
          local childrenAlsoNotHit = true
          for j,k in pairs(activeMouseElement.children) do
            if k==hit then childrenAlsoNotHit = false; break end
          end
          if childrenAlsoNotHit == true and activeMouseElement.mouseAwayGreedy then activeMouseElement:mouseAwayGreedy() end -- none of activeMouseElement or its children are hit 
        end
        singleClick = nil
        toolTipTimer = nil
      end
      activeMouseElement = hit
    end
    
    if isCap == 0 and mouseCapOld == 1 then -- mouse-up, reset stuff
      dragStart, singleClick = nil, nil
      if doReaperGetOnMouseUp then doReaperGet, doReaperGetOnMouseUp = true, nil end
      if activeMouseElement then activeMouseElement:mouseUp() end
      if dropTarget then
        if dropTarget.onDragRelease then
          dropTarget.onDragRelease(dropTarget)
        end
        --msg('release drag')
        dropSource, dropTarget = nil, nil
      end
    if dropSource and dropSource.onDragAbandon then
      dropSource:onDragAbandon()
      --msg('abandon drag')
    end
    end
    
    if isCap == 1 and mouseCapOld == 0 then for _, watch in pairs(clickWatches) do watch(hit) end end -- tell anything watching what got clicked; a nil hit means the click landed on nothing

    if activeMouseElement ~= nil then
      if isCap == 0 or mouseCapOld == 0 then
        activeMouseElement:mouseOver()
        activeMouseElement:showTooltip()
      end
      if wheel_amt ~= 0 then       
        activeMouseElement:mouseWheel(wheel_amt)
      end
       
      if isCap == 1 then -- mouse down
        local modifiers = {ctrl=(gfx.mouse_cap & 4)~=0, shift=(gfx.mouse_cap & 8)~=0, alt=(gfx.mouse_cap & 16)~=0, cmd=(gfx.mouse_cap & 32)~=0 }
        activeMouseElement:mouseDown(modifiers)
        
      local x,y = gfx.mouse_x,gfx.mouse_y
      
      if clickAwayWatches and #clickAwayWatches > 0 then
        for i = #clickAwayWatches, 1, -1 do
          if clickAwayWatches[i] and clickAwayWatches[i].arrX and clickAwayWatches[i].arrY and clickAwayWatches[i].arrW and clickAwayWatches[i].arrH then
            local elX, elY, elW, elH = clickAwayWatches[i].arrX, clickAwayWatches[i].arrY, clickAwayWatches[i].arrW, clickAwayWatches[i].arrH
            --msg('clickAwayWatch, about to check clickedOutside ')
            local clickedOutside = (x < elX) or (x > elX + elW) or (y < elY) or (y > elY + elH)
            
            if clickedOutside and clickAwayWatches[i].onClickAway then clickAwayWatches[i]:onClickAway() end 
          end
        end
      end
      
      if firstClick == nil or last_click_time == nil then -- double click detection
        firstClick = {gfx.mouse_x,gfx.mouse_y}
        last_click_time = nowTime
      else if nowTime < last_click_time+.25 and math.abs((x-firstClick[1])*(x-firstClick[1]) + (y- firstClick[2])*(y- firstClick[2])) < 4 
       and activeMouseElement and activeMouseElement.doubleClick then 
        activeMouseElement:doubleClick() 
        firstClick = nil
        else
          firstClick = nil
        end 
      end
         
      end
      
      if isCap == 2 and mouseCapOld == 0 and activeMouseElement.onMouseDownRight then activeMouseElement:onMouseDownRight() end
    end
    
    mouseXold, mouseYold, mouseCapOld = gfx.mouse_x, gfx.mouse_y, isCap
  end
  
  -- changes from Reaper, also on init
  chgidx = reaper.GetProjectStateChangeCount(0)
  local activeProject = reaper.EnumProjects(-1) -- because OMG chgidx is per project
  if chgidx ~= lastchgidx or activeProject ~= lastSeenProject or doReaperGet == true then
    local projectChanged = activeProject ~= lastSeenProject
    lastSeenProject = activeProject
    --msg('project state change '..chgidx)
    rawRulerHeight = reaper.GetSetProjectInfo(0, 'RULER_HEIGHT', 0 ,false)
    rulerHeight = rawRulerHeight * gfx.ext_retina / scaleMult    -- ruler changes height at exact gfx.ext_retina, not rounded to misc_dpi_translate values, correct for the difference
    local masterVisible =  reaper.GetMasterTrackVisibility()&1
    local trackCount = reaper.CountTracks(0)
    local currentTheme = getCurrentTheme()

    if doPopulate==true or projectChanged or trackCountOld==nil or trackCount ~= trackCountOld or masterVisibleOld==nil or masterVisible~=masterVisibleOld or rulerHeightOld==nil or rulerHeight~=rulerHeightOld or currentTheme~=themeTitle then
      if themeTitle~=nil and currentTheme~=themeTitle then indexParams() end
      doPopulate = true -- the els will be wrong, start again
      trackCountOld, masterVisibleOld, rulerHeightOld = trackCount, masterVisible, rulerHeight

    else -- things are unchanged, so okay to tell all the els to do their onReaperChange()
      local stripsAreStale = false
      if currentPageIsScrollBuffer and trackContainer and trackContainer.stripByTrack then
        for stripTrack in pairs(trackContainer.stripByTrack) do
          if reaper.ValidatePtr2(0, stripTrack, 'MediaTrack*')~=true then stripsAreStale = true; break end -- validatePtr2 checks the track is valid and in THIS project
        end
      end
      if stripsAreStale then doPopulate = true
      else for _,drawBlock in pairs(els) do for j,k in pairs(drawBlock) do if k.onReaperChange and k.offStage~=true then k:onReaperChange(k) end end end
      end
    end
    doArrange, lastchgidx, doReaperGet = true, chgidx, false

  end
  
  
  --scrollWatch

  if currentPageIsScrollBuffer then scrollWatchCheck() end
  
  
  -- changes every FPS
  nowTime = reaper.time_precise()
  for i,k in pairs(needingFps) do 
    if k.myNextFpsTime == nil or nowTime > k.myNextFpsTime then
      k:onFps()
      local elementFps = k.myFps or fps -- use element's FPS rate if specified, otherwise use global fps
      k.myNextFpsTime = nowTime + (1/elementFps)
    end
  end
  
  -- changes because a Timer is running
  if Timers then
    for j,k in pairs(Timers) do --iterate Timers
      if nowTime > k.Timers[j] then -- Timer has expired
        if k.onTimerComplete[j] then k.onTimerComplete[j]() end
        removeTimer(k,j)
      end
    end
  end
  
  -- change in window size
  if gfxWold ~= gfx.w or gfxHold ~= gfx.h then
    for _,drawBlock in pairs(els) do
      for j,k in pairs(drawBlock) do
        if k.onGfxResize then k.onGfxResize(k) end
      end
    end
    doArrange = true
    --doPopulate = true
    gfxWold, gfxHold = gfx.w, gfx.h
  end
  
  -- change in window position 
  screentoclientX, screentoclientY = gfx.screentoclient(0,0)
  if screentoclientXOld~=nil and (screentoclientXOld~=screentoclientX or screentoclientYOld~=screentoclientY) then --window has moved 
    doPopulate = true
  end
  screentoclientXOld, screentoclientYOld = screentoclientX, screentoclientY
  
  -- change in screen DPI
  if gfx.ext_retina ~= ext_retinaOld or ext_retinaOld == nil then
    local nScale = 1
    if gfx.ext_retina > 1.33 then nScale = 1.5 end
    if gfx.ext_retina > 1.66 then nScale = 2 end
    setScale(nScale)
    if ext_retinaOld ~= nil then -- DPI has changed 
      --doScaleDimensions = true
      doPopulate = true -- certainty is more fun
    end
    ext_retinaOld = gfx.ext_retina
    
  end
  
  if isMouseMoving and isMouseMoving == true and isCap~=0 then -- only check these things if mouse is active
    
    if (0<=gfx.mouse_x) and (gfx.mouse_x<=gfx.w) and (0<=gfx.mouse_y) and (gfx.mouse_y<=gfx.h) then reaper.SetCursorContext( 0 ) end -- don't take focus
    isMouseMoving = false
  
  end
  
  
  if doScaleDimensions == true then -- iterate all elements and do image and size/position scaling on them
    for db, drawBlock in eachDrawBlockInOrder() do
      for i, el in ipairs(drawBlock) do
        if el.img then el.imgIdx = nil end -- clearing the imagIdx will causes El:primitive draw to do scaleToDrawImg() and getImage()
        el:scaleDimensions()
      end
    end
    doScaleDimensions = nil
  end
  
  if doPopulate == true then
    populate(activePage.value or nil)
    --msg('populate')
    doPopulate = nil
    doReaperGet = true
  end

  
    
  -- Everything is arranged. doArrange is cleared at the start, and generally that will be that. However, an element's onArrange might set doArrange true again, 
  -- perhaps because it has resized but has flow dependents, so round we go again. Caps at 4 iterations.
  local arrangePasses = 0
  while doArrange == true and arrangePasses < 4 do
    doArrange = false
    arrangePasses = arrangePasses + 1
    for db, drawBlock in eachDrawBlockInOrder() do -- iterates the drawBlocks in order, tolerates any that are missing
      for i, el in ipairs(drawBlock) do
        if el.arrange then
          if el.flow==true and el.parent and el.parent.children and el.flowEl==nil then
            for k, child in ipairs(el.parent.children) do -- increment parent's children looking for yourself
              if child == el then
                for j = k-1, 1, -1 do -- now go back one, skipping any sibling flagged as ignoredByFlow
                  if not el.parent.children[j].ignoredByFlow then el.flowEl = el.parent.children[j]; break end --assign that as flowEl
                end
                break
              end
            end
          end
          el:arrange()
        end
      end
    end
  end



  if activelyResizingH and resizeBand and dirtyZones then -- we are resizing and there is a dirtyZone, but ignore it here - activelyResizingH is taking care of drawing that
    dirtyZones[trackContainer.drawBlock] = nil
    if next(dirtyZones) == nil then dirtyZones = nil end -- you just killed the last dirtyZone
  end

  if dirtyZones or doComposite then -- then draw something.

   if dirtyZones then -- ooh you dirty buffer

    local bufferResized = false
    for db in pairs(els) do -- db is the drawBlock number / buffer index, which is the first level of [els]
      if directDrawBlocks[db] then goto allocContinue end -- directDraw blocks have no buffer to allocate/clear
      if activelyResizingH and resizeBand and db == drawBlockIndex.content then goto allocContinue end -- the content block is frozen during a 3-slice resize, its buffer is the picture being sliced
      local _, _, expW, expH = MinMaxRectToXYWH(wholeBlockRect(db)) -- this block's bounding element WH, or W and scrollBuffer H
      local tiles = blockTileCount(db, expH)
      for t = 1, tiles do -- the buffer might be made up of tiles, each up to 8192 tall
        local idx, tileH = tileIdx(db, t), math.min(8192, expH - (t-1)*8192)
        local curW, curH = gfx.getimgdim(idx)
        local sizeChanged = expW>0 and tileH>0 and (curW ~= expW or curH ~= tileH)
        if sizeChanged or (justPopulated and expW>0 and tileH>0) then -- (re)allocate if needed, and in either case fully clear the buffer
          if sizeChanged then gfx.setimgdim(idx, expW, tileH) end
          gfx.dest = idx
          gfx.muladdrect(0, 0, expW, tileH, 0,0,0,0, 0,0,0,0) -- wipe the whole buffer to transparent, because undrawn bits were showing crap
          gfx.dest = drawTarget
          bufferResized = true
        end
      end
      if db == drawBlockIndex.content then -- any tiles beyod this are from being previously taller, clear them
        for t = tiles+1, (contentTileCount or 1) do gfx.setimgdim(tileIdx(db, t), 0, 0) end
        contentTileCount = tiles
      end
      ::allocContinue::
    end
    if bufferResized or justPopulated then dirtyZoneTheWholeBlock() end -- dirty everything so the background + all els repaint across the freshly-cleared buffers
    justPopulated = nil -- done, clear that



    for db, dz in pairs(dirtyZones) do  -- db is the index of each drawBlock, dz is the table of dirtyZone coordinates

      if directDrawBlocks[db] then goto redrawContinue end -- directDraw blocks have no buffer; their dirtyZone only exists to trigger a composite
      if activelyResizingH and resizeBand and db == drawBlockIndex.content then goto redrawContinue end -- the content block is frozen during a 3-slice resize, its buffer is the picture being sliced
      local bx, by, bw, bh = blockXYWH(db) -- this drawBlock's region (its bounds element, or the whole window)
      local _, _, bufW, bufH = MinMaxRectToXYWH(wholeBlockRect(db)) -- the buffer's actual size; bouding element WH, or its W and the big scrollBuffer H

      -- clip the dirtyZone to this block's buffer so we don't blit into the abyss
      local clip = rectIntersection(dz, XYWHtoMinMaxRect(bx, by, bufW, bufH)) -- interesect the dirtyZone with the drawBlock's true XYWH
      if clip and scrollBufferContentH(db)==nil then clip = rectIntersection(clip, XYWHtoMinMaxRect(0, 0, gfx.w, gfx.h)) end -- then intersect that with the script window
      if clip then -- okay there's a real bit, since rectIntersection returns nil if there was no intersection
        drawingScrollBuffer = scrollBufferContentH(db)~=nil -- this block draws its content unscrolled, and then then compsites a scrolled slice to screen
        for t = 1, blockTileCount(db, bufH) do -- the block might be made up of tiles, each tile needs to be individually rectIntersected with the dirtyZone
          local tileTop, idx = (t-1)*8192, tileIdx(db, t)
          local tileH = math.min(8192, bufH - tileTop)
          local piece = rectIntersection(clip, XYWHtoMinMaxRect(bx, by + tileTop, bufW, tileH))
          if piece then
            local dzX, dzY, dzW, dzH = MinMaxRectToXYWH(piece)
            gfx.setimgdim(buffIdx.dirtyZone, 0, 0) -- clear it first!
            gfx.setimgdim(buffIdx.dirtyZone, dzW, dzH)
            drawTarget = buffIdx.dirtyZone

            if els[db] then
              for i, el in ipairs(els[db]) do
                if el.draw and el.offStage~=true then
                  local ex, ew, eh = el.arrX or el.x or 0, el.arrW or el.w or 0, el.arrH or el.h or 0
                  local ey = (el.arrY or el.y or 0)
                  if not drawingScrollBuffer then ey = ey + (el.scrollParentY and el.scrollParentY.scrollY or 0) end
                  local drawEl = false
                  if ew>0 and eh>0 then drawEl = hasOverlap(ex, ey, ew, eh, piece) end -- if this element has size and hasOverlap returns tue, then its involved - yes to draw it
                  if drawEl then el:draw(dzX, dzY) end -- draw it, with the dirtyZone's x and y as draw offsets
                end
              end
            end

            local curBufW, curBufH = gfx.getimgdim(idx)
            if curBufW~=bufW or curBufH~=tileH then gfx.setimgdim(idx, bufW, tileH) end -- buffer is the wrong size, fix that
            gfx.dest = idx
            gfx.muladdrect(dzX-bx, dzY-by-tileTop, dzW, dzH, 0,0,0,0, 0,0,0,0) -- clear just the dirty sub-rect to transparent
            gfx.a, gfx.mode = 1, 0 -- Doing this because I might have left a mode hanging. I have already removed this once and regretted it. Leave it alone.
            gfx.blit(buffIdx.dirtyZone, 1, 0,
              0, 0, dzW, dzH,   -- source rect, coordinates are relative to the dirtyZone
              dzX-bx, dzY-by-tileTop, dzW, dzH)   -- dest rect, coordinates are relative to the buffer
          end
        end
        drawingScrollBuffer = false -- filling this block's buffer is complete so clear that
      end
      gfx.setimgdim(buffIdx.dirtyZone, 0, 0) -- kill that.

      ::redrawContinue::
    end

   end -- end of `if dirtyZones` element-buffer redraw

    -- Buffers are complete, either unchanged or with new dirtyzones drawn. Composite to screen in order.
    gfx.dest = -1 -- to screen
    setCol(scriptBGcol)
    gfx.rect(0, 0, gfx.w, gfx.h, 1) -- spaffing scriptBGcol everywhere first
    for db, drawBlock in eachDrawBlockInOrder() do -- iterates the drawBlocks in order, tolerates any that are missing


      if #drawBlock>0 and directDrawBlocks[db] then -- special directDraw block: blit its elements straight to the screen
        local prevDrawTarget = drawTarget
        gfx.dest, drawTarget, drawingScrollBuffer = -1, -1, false
        local winRect = XYWHtoMinMaxRect(0, 0, gfx.w, gfx.h)
        for i, el in ipairs(drawBlock) do
          if el.draw and el.offStage~=true then
            local ex, ew, eh = el.arrX or el.x or 0, el.arrW or el.w or 0, el.arrH or el.h or 0
            local ey = (el.arrY or el.y or 0) + (el.scrollParentY and el.scrollParentY.scrollY or 0)
            if ew>0 and eh>0 and hasOverlap(ex, ey, ew, eh, winRect) then el:draw(0, 0) end -- 0,0 offset = absolute screen coords

          end
        end

        drawTarget, gfx.dest = prevDrawTarget, -1
      elseif #drawBlock>0 then -- block isn't empty
        local bx,by,bw,bh = blockXYWH(db)
        if bw>0 and bh>0 then -- block might be zero dimension, e.g. if it is offStage, then skip it
          local w, h = gfx.getimgdim(db) -- 0,0 means its buffer was never set
          
          if activelyResizingH and resizeBand and trackContainer and db == trackContainer.drawBlock then -- live height resize: composite this block from the snapshot in three slices (above/middle/below)


            compositeResizeBand(db, bx, by, bw, bh)
          elseif not (w==0 and h==0) then
            local srcY, destY, sliceH = 0, by, bh
            if scrollBufferContentH(db) then -- if its in the table then it needs to be checked for needing slicing
              srcY = -toNearestPixel(blockScrollY(db))
              if srcY < 0 then destY = by - srcY; sliceH = bh + srcY; srcY = 0 end -- content starts below the viewport top then show background above it rather than a non-existant 'above' buffer area 
              local blockH = blockBufferH(db)
              if srcY+sliceH > blockH then sliceH = blockH-srcY end -- don't make the slice bigger than the buffer
            end
            if sliceH > 0 then blitBlockSlice(db, srcY, sliceH, bx, destY, bw) end -- blit a slice of buffer to the screen
          end
          
        end
      end
    end
    
    
    

    displayRedraws = nil -- nil, 'all' or a drawBlock number

    if displayRedraws and dirtyZones then
      if displayRedraws == 'all' then -- tint every dirtyZone
        for db, dz in pairs(dirtyZones) do
          local dx, dy, dw, dh = MinMaxRectToXYWH(dz)
          gfx.muladdrect(dx, dy, dw, dh, 1,1,1,1, math.random()/3, math.random()/3, math.random()/3, 0)
        end
      elseif type(displayRedraws) == 'number' and dirtyZones[displayRedraws] then -- tint only the specified drawBlock's dirtyZone
        local dx, dy, dw, dh = MinMaxRectToXYWH(dirtyZones[displayRedraws])
        gfx.muladdrect(dx, dy, dw, dh, 1,1,1,1, math.random()/3, math.random()/3, math.random()/3, 0)
      end
    end
    
    dirtyZones = nil
    doComposite = nil
  end

  if c >= 0 then reaper.runloop(runloop) end


end


----------------------------

fps=10
dragCache = {}
needingFps = { }
lastchgidx = 0
mouseWheelAccum = 0
mouseCapOld = 0
doScaleDimensions = true
doArrange = true

dragWagon = El:rect{parent='none', x=0, y=50, w=20, h=20, col={255,0,0}, interactive = false, offStage = true, excludeFromDirtyZone=true, -- dragWagon lives outside canvas so it doesn't get purged by populate

  onDrag = function(dX, dY, self)
    --msg('dragWagon onDrag '..dX..'  '..dY)
    --other elements may write their own onDrag for the dragWagon
  end,
  onMouseMove = function(self)
    --msg(' onMouseMove '..gfx.mouse_x..'   '..gfx.mouse_y)
    if self.offStage~= true then doArrange = true end
  end,
  onArrange = function(self)
    if gfx.mouse_x>0 and gfx.mouse_x<gfx.w and gfx.mouse_y>0 and gfx.mouse_y<gfx.h then
      --if doCounter==nil then doCounter = 0 end
      --doCounter = doCounter+1
      --msg('doing '..doCounter..'  '..gfx.mouse_x..'  ,  '..gfx.mouse_y)
      self.arrX, self.arrY = gfx.mouse_x, gfx.mouse_y
    end
  end
  }

runloop()


function Quit()
  reaper.set_action_options(8) -- flag&8: set script toggle state off
  d,x,y,w,h=gfx.dock(-1,0,0,0,0)
  reaper.SetExtState(sTitle,"wndw",w,true)
  reaper.SetExtState(sTitle,"wndh",h,true)
  reaper.SetExtState(sTitle,"dock",d,true)
  reaper.SetExtState(sTitle,"wndx",x,true)
  reaper.SetExtState(sTitle,"wndy",y,true)
  reaper.SetExtState(sTitle,'customColStrength', customColStrength.value, true)
  reaper.SetExtState(sTitle,'minimumCustomColLum', minimumCustomColLum.value, true)
  reaper.SetExtState(sTitle,'paletteSize', swatchSize.value, true) -- key kept as 'paletteSize' from when swatchSize was called that
  reaper.SetExtState(sTitle,'showGradientColumn', showGradientColumn, true)
  if selectedPaletteName.value then reaper.SetExtState(sTitle,'selectedPalette', selectedPaletteName.value, true) end
  reaper.SetExtState(sTitle,'useExtPicker', useExtPicker, true)
  reaper.SetExtState(sTitle,'toolbarCablePreviews', toolbarCablePreviews, true)
  reaper.SetExtState(sTitle,'maxRecentSendTargets', maxRecentSendTargets.value, true)
  reaper.SetExtState(sTitle,'maxPopularSends', maxPopularSends.value, true)
  reaper.SetExtState(sTitle,'wheelsTarget', wheelsTarget, true)
  reaper.SetExtState(sTitle,'cableStyleAssignMaster', cableStyleAssign.master, true)
  reaper.SetExtState(sTitle,'cableStyleAssignSend', cableStyleAssign.send, true)
  reaper.SetExtState(sTitle,'cableStyleAssignSend3plus', cableStyleAssign.send3plus, true)  
  reaper.SetExtState(sTitle,'cableStyleAssignSendMute', cableStyleAssign.sendMute, true)
  reaper.SetExtState(sTitle,'cableStyleAssignSendMidi', cableStyleAssign.sendMidi, true)
  reaper.SetExtState(sTitle,'cableStyleAssignReceive', cableStyleAssign.receive, true)
  reaper.SetExtState(sTitle,'cableStyleAssignReceive3plus', cableStyleAssign.receive3plus, true)  
  reaper.SetExtState(sTitle,'cableStyleAssignReceiveMute', cableStyleAssign.receiveMute, true)
  reaper.SetExtState(sTitle,'cableStyleAssignReceiveMidi', cableStyleAssign.receiveMidi, true)
  reaper.SetExtState(sTitle,'cableColMaster', reaper.ColorToNative(cableCols.master[1], cableCols.master[2], cableCols.master[3]), true)
  reaper.SetExtState(sTitle,'cableColSend', reaper.ColorToNative(cableCols.send[1], cableCols.send[2], cableCols.send[3]), true)
  reaper.SetExtState(sTitle,'cableColSend3plus', reaper.ColorToNative(cableCols.send3plus[1], cableCols.send3plus[2], cableCols.send3plus[3]), true)  
  reaper.SetExtState(sTitle,'cableColSendMute', reaper.ColorToNative(cableCols.sendMute[1], cableCols.sendMute[2], cableCols.sendMute[3]), true)
  reaper.SetExtState(sTitle,'cableColSendMidi', reaper.ColorToNative(cableCols.sendMidi[1], cableCols.sendMidi[2], cableCols.sendMidi[3]), true)
  reaper.SetExtState(sTitle,'cableColReceive', reaper.ColorToNative(cableCols.receive[1], cableCols.receive[2], cableCols.receive[3]), true)
  reaper.SetExtState(sTitle,'cableColReceive3plus', reaper.ColorToNative(cableCols.receive3plus[1], cableCols.receive3plus[2], cableCols.receive3plus[3]), true)  
  reaper.SetExtState(sTitle,'cableColReceiveMute', reaper.ColorToNative(cableCols.receiveMute[1], cableCols.receiveMute[2], cableCols.receiveMute[3]), true)
  reaper.SetExtState(sTitle,'cableColReceiveMidi', reaper.ColorToNative(cableCols.receiveMidi[1], cableCols.receiveMidi[2], cableCols.receiveMidi[3]), true)
  reaper.SetExtState(sTitle,"cableUseCColMaster",cableUseCCol.master,true)
  reaper.SetExtState(sTitle,"cableUseCColSend",cableUseCCol.send,true)
  reaper.SetExtState(sTitle,"cableUseCColSend3plus",cableUseCCol.send3plus,true)  
  reaper.SetExtState(sTitle,"cableUseCColSendMute",cableUseCCol.sendMute,true)
  reaper.SetExtState(sTitle,"cableUseCColSendMidi",cableUseCCol.sendMidi,true)
  reaper.SetExtState(sTitle,"cableUseCColReceive",cableUseCCol.receive,true)
  reaper.SetExtState(sTitle,"cableUseCColReceive3plus",cableUseCCol.receive3plus,true)  
  reaper.SetExtState(sTitle,"cableUseCColReceiveMute",cableUseCCol.receiveMute,true)
  reaper.SetExtState(sTitle,"cableUseCColReceiveMidi",cableUseCCol.receiveMidi,true)
  reaper.SetExtState(sTitle,"msrShowMaster",msr.showMaster,true)
  reaper.SetExtState(sTitle,"msrShowSend",msr.showSend,true)
  reaper.SetExtState(sTitle,"msrShowReceive",msr.showReceive,true)
  reaper.SetExtState(sTitle,"showLinks",showLinks,true) 
  reaper.SetExtState(sTitle,"allowMasterParentDrag",allowMasterParentDrag,true)
  reaper.SetExtState(sTitle,"startWithReaper",startWithReaper,true)
  reaper.SetExtState(sTitle,"allowCableMousewheel",allowCableMousewheel,true)  
  reaper.SetExtState(sTitle,'cableStylingPage', cableStylingPage.value, true)
  reaper.SetExtState(sTitle,'scriptBGbrightness', scriptBGbrightness.value, true)
  reaper.SetExtState(sTitle,'toolTipDelay', toolTipDelay.value, true)
  reaper.SetExtState(sTitle, 'cableColPresetsOldestIdx', tostring(cableColPresetsOldestIdx), true)
  for i = 7, 12 do
    if cableColPresets[i] then --save the 7-12 of cableColPresets, which are the user chosen cols
      reaper.SetExtState(sTitle, 'cableColPreset'..i, reaper.ColorToNative(cableColPresets[i][1], cableColPresets[i][2], cableColPresets[i][3]), true)
    end
  end
  reaper.SetExtState(sTitle,'activePage', activePage.value, true)
  reaper.SetExtState(sTitle,"notesColText",notesColText,true)
  reaper.SetExtState(sTitle,"notesParagraph",notesParagraph,true)
  reaper.SetExtState(sTitle,'noteStyle', noteStyle.value, true)  
  reaper.SetExtState(sTitle,'noteSize', noteSize.value, true)
  reaper.SetExtState(sTitle,'noteType', noteType.value, true) 
  reaper.SetExtState(sTitle,"folderZeroIndent",folderZeroIndent,true)
  reaper.SetExtState(sTitle,"folderColEnvs",folderColEnvs,true)
  reaper.SetExtState(sTitle, 'folderEnvDefCol', reaper.ColorToNative(folderEnvDefCol[1], folderEnvDefCol[2], folderEnvDefCol[3]), true)
  reaper.SetExtState(sTitle,"folderColSendEnvs",folderColSendEnvs,true)
  reaper.SetExtState(sTitle,"envLaneEnvsName",envLaneEnvsName,true)
  reaper.SetExtState(sTitle,"deferDraggedFolderChanges",deferDraggedFolderChanges,true)
  reaper.SetExtState(sTitle,"fpUseThemeBgCol",foldersPrefs.fpUseThemeBgCol,true)
  reaper.SetExtState(sTitle,"fpShowPinButton",foldersPrefs.fpShowPinButton,true)
  reaper.SetExtState(sTitle,"fpShowHideButton",foldersPrefs.fpShowHideButton,true)
  reaper.SetExtState(sTitle,"fpShowFreezeButton",foldersPrefs.fpShowFreezeButton,true)
  reaper.SetExtState(sTitle,"fpShowSpacerButton",foldersPrefs.fpShowSpacerButton,true)
  reaper.SetExtState(sTitle,"fpShowFLButton",foldersPrefs.fpShowFLButton,true)
  reaper.SetExtState(sTitle,"fpShowLockHeightButton",foldersPrefs.fpShowLockHeightButton,true)
  reaper.SetExtState(sTitle,"fpShowTrackLabel",foldersPrefs.fpShowTrackLabel,true) 
  reaper.SetExtState(sTitle,"epShowLaneButton",envsPrefs.epShowLaneButton,true)
  reaper.SetExtState(sTitle,"epShowHideButton",envsPrefs.epShowHideButton,true)
  reaper.SetExtState(sTitle,"epShowClearButton",envsPrefs.epShowClearButton,true) 
  reaper.SetExtState(sTitle,'fpBgCol',reaper.ColorToNative(foldersPrefs.fpBgCol[1], foldersPrefs.fpBgCol[2], foldersPrefs.fpBgCol[3]), true)
  gfx.quit()
end
reaper.atexit(Quit)
