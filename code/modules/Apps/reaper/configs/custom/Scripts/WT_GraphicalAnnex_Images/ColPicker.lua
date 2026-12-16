sTitle = "ColPicker"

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

function toNearestPixel(n) return math.floor(n + 0.5) end -- round a fractional pixel coordinate/size to the nearest whole pixel

function math.Clamp(val, min, max)
  return math.min(math.max(val, min), max)
end

function math.Round(number, decimalPlaces)
  local precision = 10^(decimalPlaces*-1)
  local number = number + (precision / 2); -- make value >#.5 round up and <#.5 to round down.
  return math.floor(number / precision) * precision
end

phi = (1+math.sqrt(5))/2 -- for golden business

function appendToFunc(existing, extra) -- add extra gubbins to an existing function, e.g local onDrag needing to do work AND graphics changes. Bit hacky, ruins returns.
  if not existing then return extra end
  return function(...) existing(...) extra(...) end
end


  --tonumber(reaper.GetExtState(sTitle,"wndw")) or 720,
  --tonumber(reaper.GetExtState(sTitle,"wndh")) or 480,
winW, winH = 510, 360
gfx.init(sTitle, winW, winH,
  tonumber(reaper.GetExtState(sTitle,"dock")) or 0,
  tonumber(reaper.GetExtState(sTitle,"wndx")) or 100,
  tonumber(reaper.GetExtState(sTitle,"wndy")) or 50
  )
  

scriptBGbrightness = {value = 100}
toolTipDelay = {value = 0.8}
selectedPaletteName = {value=nil}
if reaper.HasExtState(sTitle, 'selectedPalette')==true then selectedPaletteName.value = reaper.GetExtState(sTitle, 'selectedPalette') end
pickedCol = {reaper.ColorFromNative(tonumber(reaper.GetExtState(sTitle,"pickedCol")) or 9013633)}



  ----- ANNEX INTERACTION ------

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

colPickExtState = 'WT Graphical Annex ColPick' -- the reaper-extstate.ini section that the Annex uses to talk to this.
local startCol = tonumber(reaper.GetExtState(colPickExtState, 'start'))
if startCol then
  pickedCol = {reaper.ColorFromNative(startCol)}
  reaper.DeleteExtState(colPickExtState, 'start', false)
end

if reaper.HasExtState(colPickExtState, 'userPalette') then
  userPaletteCols = strToCols(reaper.GetExtState(colPickExtState, 'userPalette'))
  reaper.DeleteExtState(colPickExtState, 'userPalette', false)
end

function colPickAnswer(col)
  reaper.SetExtState(colPickExtState, 'result', col and reaper.ColorToNative(col[1], col[2], col[3]) or 'cancelled', false)
  colPickAnswered, doQuit = true, true
end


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
  if gfx.w < winW*scaleMult or gfx.h < winH*scaleMult then gfx.init('', math.max(gfx.w, winW*scaleMult), math.max(gfx.h, winH*scaleMult)) end -- Scale the window. "If window is already open, a non-empty name will re-title window, or an empty title will resize window."
  doArrange = true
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

function RGBtoHSB(r,g,b) -- rgb 0-255
  r, g, b, h, s = r/255, g/255, b/255, 0, 0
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


function text(str,x,y,w,h,align,col,style,lineSpacing,vCenter,wrap,paragraphSpacing)
  local lineSpace = (lineSpacing or 11)*scaleMult
  local paraSpace = paragraphSpacing and (paragraphSpacing*scaleMult) or lineSpace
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

  if vCenter ~= false and #lines > 1 then y = y-lineSpace/2 end

  for k,v in ipairs(lines) do
    local lineStr = (type(v) == 'table') and v.line or v
    if lineStr == '<hr>' then -- draw a horizontal line
      local lineY = y + math.floor(lineSpace/2)
      gfx.line(x, lineY, x + (w or 100), lineY)
    else
      gfx.x, gfx.y = x,y
      gfx.drawstr(lineStr,align or 0,x+(w or 0),y+(h or 0))
    end

    local useSpace = lineSpace
    if type(v) == 'table' and v.endsWithNewline and paraSpace then -- then its the lst line of a wrapped paragraph
      useSpace = paraSpace
    end
    y = y + useSpace -- bump y for the next line

  end
end

function textWrap(str,w) -- returns array of wrapped lines with metadata about newlines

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
        while w>0 and  length>w and string.len(measure_s)>1 do -- split up a long word, decimating measure_s as we go.
          local wlen = string.len(measure_s) - 1
          while wlen > 0 do
            local sstr = string.format("%s%s",measure_s:sub(1,wlen), wlen>1 and "-" or "")
            local slen = gfx.measurestr(sstr)
            if slen <= w or wlen == 1 then
              table.insert(linesFromThisParagraph, sstr)
              measure_s = measure_s:sub(wlen+1)
              length = gfx.measurestr(measure_s)
              break
            end
            wlen = wlen - 1
          end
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


  --------- IMAGES ----------


-- Buffers 1+ are matched indexes with the drawBlock that uses them
buffIdx = { -- registry of indexes of fixed buffers for assorted stuff; add future fixed buffers here
  imgOffset     = 200,  -- image buffers start here (range, grows upward)
  dirtyZone     = 1021, -- the dirtyZone scratch buffer
  vertText      = 1022, -- to do text rotation to vertical
  colIImgMask   = 1023, -- for when using an image to mask a solid colour
}

bufferPinkValues ={}
drawTarget = -1 -- if in doubt, draw to screen


function loadImage(idx, name)

  local i = idx
  if i then
    local str = slashFix(script_path.."/"..name..".png")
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
    local h,w = gfx.getimgdim(i)
    if h==0 and w==0 then buf=i end
    i = i+1
  end
  imageIndex[img] = buf -- ...and assign it
  loadImage(buf, img)
  return buf
end


function pinkBlit(img, srcx, srcy, destx, desty, tx, ly, bx, ry, unstretchedC2W, unstretchedR2H, stretchedC2W, stretchedR2H, imageTile, buffer, bufferPreexists)

  if imageTile == true and ((stretchedC2W>unstretchedC2W) or (stretchedR2H>unstretchedR2H)) then -- will not directly pinkBlit, it will recursively pinkBlit a grid of tiles

    if buffer and not bufferPreexists then
      gfx.dest = buffer
      gfx.setimgdim(buffer, tx+bx+stretchedC2W-2, ly+ry+stretchedR2H-2) -- create the buffer for this mask.
      destx, desty = 0, 0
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
        gfx.setimgdim(buffer, tx+bx+stretchedC2W-2, ly+ry+stretchedR2H-2) -- create the buffer for this mask.
        gfx.dest = buffer
        destx, desty = 0, 0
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
  local str = slashFix(script_path.."/"..name..".cur")
  local f = io.open(str, "rb")
  if not f then reaper.ShowMessageBox("file open failed : "..name..'.cur', sTitle, 0);  return end
  local data = f:read("a")
  return 'base64:'..base64_encode(data)
end

curEyedropper = loadCur('eyedropper')
curEyedropperFilled = loadCur('eyedropper_filled')
curIbeam, curUpDown, curLeftRight = 32513, 32645, 32644 -- the Windows IDC_IBEAM, IDC_SIZENS and IDC_SIZEWE cursors

function applyCursor(cur, el)
  if cursorOverride then cur = cursorOverride(el) end -- so elements can have special cursor behaviour. Used by armed eyedropper.
  cur = cur or 32512
  if type(cur)=='string' then gfx.setcursor(0, cur) -- a named custom cursor from loadCur
  else gfx.setcursor(cur) -- a cursor ID number
  end
end




---------- ELEMENTS ----------


els = {}
drawBlockBoundsEls = {} -- a table of pointers to els that define drawBlock bounds. Indexed same as the drawBlocks themselves.
drawBlockIndex = {
  base           = 1, -- default, where the panel lives
  dropDown       = 8, -- dropdown menus
}
fullWindowBlocks = { [drawBlockIndex.base] = true } -- blocks whose region is always the whole window not a bounds element, when blockXYWH is asked it'll just return gfx.w/gfx.h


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
      if o.img and o.iType==3 then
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
      if (mouseCapOld == 0 or o.repeatMouseDown) and o.onMouseDown then o.onMouseDown(o, mods) end 
      if o.onDrag then
        dX, dY = mouseDrag(self)
        o.onDrag(dX, dY, self)
      end
    end
  end
  if o.mouseUp~=nil then o.mouseUp(o)
  else o.mouseUp = function(self)
  if o.mouseOverCursor or cursorOverride then applyCursor() end  -- default cursor
    end
  end
  if o.mouseWheel~=nil then o.mouseWheel(o)
  else o.mouseWheel = function(self)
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
        return el.arrX or 0, el.arrY or 0, el.arrW, el.arrH or gfx.h
      end
    end
    return 0,0,0,0 -- nothing qualified
  end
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
  return XYWHtoMinMaxRect(bx, by, bw, bh)
end

function dirtyZoneTheWholeBlock(db) -- optionally call with no db block defined to nuke the site from orbit
  if dirtyZones == nil then dirtyZones = {} end
  if db then -- called with a block defined, do that block
    dirtyZones[db] = wholeBlockRect(db)
  else -- called without a block defined, dirtyZone them all (each clamped to its own block region)
    for b in pairs(els) do dirtyZones[b] = wholeBlockRect(b) end -- drawBlocks are the first level of the els table
  end
end


function hasOverlap(x, y, w, h, dirtyZone) -- returns true if the rect (x,y,w,h) overlaps the dirty zone rectangle
  return x < dirtyZone.xMax and (x + w) > dirtyZone.xMin and y < dirtyZone.yMax and (y + h) > dirtyZone.yMin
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

        if ((o.arrY or o.y) + (o.arrH or o.h) + yPadding) > ((o.parent.arrY or o.parent.y) + (o.parent.arrH or o.parent.h)) then
          o.flowHidden = true -- el has extended below the bottom of its parent
        end

      else
        o.arrX = (o.parent.arrX or o.parent.x or 0) + o.arrX + xPadding
        o.arrY = (o.parent.arrY or o.parent.y or 0) + o.arrY + yPadding
      end

      if o.arrX+o.arrW+xPadding > (o.parent.arrX or o.parent.x) + (o.parent.arrW or o.parent.w) then o.parentClippedHidden = true end -- doesn't fit inside parent
      if o.arrY+o.arrH+yPadding > (o.parent.arrY or o.parent.y) + (o.parent.arrH or o.parent.h) then o.parentClippedHidden = true end -- doesn't fit inside parent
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

  AddEl(o)
  setmetatable(o, self)
  return o
end

function El:dirtyWholeBlock()
  dirtyZoneTheWholeBlock(self.drawBlock)
end

function El:purge()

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
    local drawX, drawY, drawW, drawH = (self.arrX or self.x) - offsetX, (self.arrY or self.y) - offsetY, self.arrW or self.w, self.arrH or self.h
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

          if needsStretching then -- do pink stretching
            local srcW = (frameW and frameW+2-tx-bx) or (self.measuredImgW-tx-bx)
            pinkBlit(self.imgIdx, srcX, srcY, drawX, drawY, tx, ly, bx, ry, srcW, self.measuredImgH-ly-ry, drawW-tx-bx+pinkWH, drawH-ly-ry+pinkWH, imageTile, maskBuffer)
          else --its a pink image, but its going to drawn at size, so just simple blit it.
            if maskBuffer then msg('Error : tried simplified blitting of a complex mask image') end
            gfx.blit(self.imgIdx, 1, 0, srcX+pinkXY, srcY+pinkXY, drawW, drawH, drawX, drawY, drawW, drawH)
          end

          if maskBuffer and needsStretching then -- pinkBlit will have prepared a mask instead of drawing to screen, now use it
            gfx.dest = maskBuffer
            gfx.muladdrect(0, 0, drawW, drawH, 0, 0, 0, (self.maskedCol[4] or 255)/255, self.maskedCol[1]/255, self.maskedCol[2]/255, self.maskedCol[3]/255, 0)
            gfx.dest = drawTarget
            gfx.blit(maskBuffer, 1, 0, 0, 0, drawW, drawH, drawX, drawY, drawW, drawH)
            gfx.setimgdim(maskBuffer, 0, 0) -- close that buffer
          end
        else --image with no pink, simple blit

          if maskBuffer then -- no pink, is masked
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
        local tx,tw = drawX + p, drawW - 2*p
        local style = (self.text.style + textScaleOffs) or 1

        if self.knockoutText==true then -- rect in text colour, with the text knocked out
          gfx.dest = buffIdx.vertText -- steal the temp buffer you use for vertical text
          gfx.setimgdim(buffIdx.vertText, tw, drawH)
          text(self.text.str,0,0,tw,drawH,self.text.align,{255,255,255},style,self.text.lineSpacing,self.text.vCenter,self.text.wrap,self.text.paragraphSpacing)
          gfx.muladdrect(0,0,tw,drawH, 0,0,0,-1, self.text.col[1]/255,self.text.col[2]/255,self.text.col[3]/255,1 ) -- invert by doing *-1 + 1. 0 becomes 1, 0.5 becomes 0.5, 1 becomes 0
          gfx.dest, gfx.a = drawTarget, (self.text.col[4] or 255)/255 -- set up to draw that to screen (well, drawTraget)
          gfx.blit(buffIdx.vertText, 1, 0, 0,0, tw,drawH, tx,drawY,tw,drawH)
          gfx.setimgdim(buffIdx.vertText,0,0) -- clear that

        else text(self.text.str,tx,drawY,tw,drawH,self.text.align,self.text.col,style,self.text.lineSpacing,self.text.vCenter,self.text.wrap,self.text.paragraphSpacing)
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

  props.onMouseDown = appendToFunc(props.onMouseDown, function(self, mods)
    if not self.onDrag then activeMouseElement = nil end --non-dragging buttons should respond to the initial mouseDown then stop listening
  end)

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
    activeMouseElement = nil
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

  local function columnise(menu) -- make columns instead of overshooting the window
    local roomBelow = (gfx.h - (container.arrY or 0) - (menu.scaledY or 0))/scaleMult
    local rows = math.max(1, math.floor((roomBelow - 2*menu.margin)/menu.rowH))
    local cols = math.max(1, math.ceil(#container.options/rows))
    rows = math.ceil(#container.options/cols) -- share the rows evenly
    menu.w, menu.h = cols*(menu.colW + menu.margin) + menu.margin, rows*menu.rowH + 2*menu.margin
    menu:scaleDimensions()
    for i, item in ipairs(menu.children) do
      item.x, item.y = menu.margin + math.floor((i-1)/rows)*(menu.colW + menu.margin), ((i-1)%rows)*menu.rowH + menu.margin
      item:scaleDimensions()
    end
  end

  container.onMouseDown = function(self)

    if self.dropStyle then -- custom drawn dropdown

      if self.dropDownMenu and self.dropDownMenu.offStage==false then -- don't worry, its born false
        self.dropDownMenu:setOffStage(true) -- dropDown is already onStage, close it
        if props.imgOpen and self.imgClosed then self.img, self.imgIdx, self.imgClosed = self.imgClosed, nil, nil end -- swap the button image
      else -- else make it or bring it onStage
        if props.imgOpen then self.imgClosed, self.img, self.imgIdx = self.img, props.imgOpen, nil end -- swap the button image
        if not self.dropDownMenu then -- first time click, make the stuff

          gfx.setfont(self.dropStyle.text.style) -- going to measure the options for the longest name.
          local longest = 0
          for i, j in ipairs(self.options) do
            local thisLength = gfx.measurestr(j or '') + 12 + (props.iconW or 0)
            if thisLength > longest then longest = thisLength end
          end

          local iHeight, margin = self.dropStyle.h or 20, self.dropStyle.margin or 0
          local subRowH, subRowGapY = props.subRowH or 0, props.subRowGapY or 0 -- height of a subRow under each row's text, with a y-offset so it can tuck in a bit
          local rowH = iHeight + subRowGapY + subRowH
          self.dropDownMenu = El:rect{ parent=container, drawBlock=drawBlockIndex.dropDown, boundElCandidate=true, x=-4, y=props.h, img=self.dropStyle.bgImg,
            w=longest +margin +margin, h=(#self.options*rowH) +margin +margin, margin=margin, rowH=rowH, colW=longest, col=self.dropStyle.col, ignoreParentClippedHidden=true, offStage=false,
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

        columnise(self.dropDownMenu)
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

function El:readout(props)
  props = props or {}
  local container = self:rect(props)
  props.value = props.value or {value=nil} -- value needs to be wrapped in a table so it can be changed withouit breaking the pointer

  local unitsStr = props.units and props.units.units -- nil if this readout has no units
  local unitsWidth, marginEater = 0, 0
  if unitsStr then
    local unitsStyle = (props.units.style or props.text.style) + textScaleOffs
    gfx.setfont(unitsStyle)
    unitsWidth = (gfx.measurestr(unitsStr) +14)/gfx.ext_retina -- Measure units string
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
    if self.displayStr then self.valueText.text.str = self.displayStr(self.value.value)
    elseif self.decimals then self.valueText.text.str = string.format("%."..self.decimals.."f", math.Round(self.value.value, self.decimals))
    else self.valueText.text.str = self.value.value
    end
    container:updateValueDependants()
    container:addToDirtyZone() -- dirty self so the readout actually re-blits
  end

  container.doubleClick = props.doubleClick or function(self)

    local unitsStr, unitsTitle = '', '' -- readouts don't have to have units
    if self.units and self.units.units then unitsStr, unitsTitle = self.units.units, ' ('..self.units.units..')' end
    local retval, user_input = reaper.GetUserInputs('Enter Value'..unitsTitle, 1, 'Value ('..self.valMin..unitsStr..' to '..self.valMax..unitsStr..'):', self.value.value)
    if retval then
      local newVal = tonumber(user_input)
      if newVal then
        self.value.value = math.Clamp(newVal, self.valMin, self.valMax)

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
      end
    end

  end
  return container
end




function El:colSwatch(props)
  props.shape, props.shapeRounding, props.flow = 'roundRect', 4, true
  props.pickableCol = true
  if props.mouseOverCursor == nil then props.mouseOverCursor = curEyedropperFilled end
  props.onMouseDown = function(self)
    if swatchPicker.armed then swatchPicker.pick({self.col[1], self.col[2], self.col[3]}) -- do the armed eyedropper click
    elseif props.onClick then props.onClick(self) -- do whatever normal onClick you might have
    else setPickedHSB(RGBtoHSB(self.col[1], self.col[2], self.col[3]))
    end
  end
  props.onMouseDownRight = function(self)
    if props.onRightClick then props.onRightClick(self) end -- the swatch's own thing, if it has one. Swatches without one do nothing.
  end
  return self:primitive(props)
end


function El:dragWheel(props)
  props = props or {}
  local inset, spacing = props.inset or 0, props.grooveSpacing or 6
  props.col, props.shape, props.shapeRounding = props.col or {30,30,30}, 'roundRect', inset*2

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


function El:stripFill(props) -- a rect ('fill') directly painted with 1px strips. El props include a 'colAt' function that describes the col (and perhaps colB for a gradient) at each i 
  local fill = self:rect(props)
  fill.draw = function(self, offsetX, offsetY) -- painted straight into the buffer, so there are no child elements to keep in step with the arranged size
    if self.offStage == true or self.parentClippedHidden == true or self.flowHidden == true then return end
    local x,y,w,h = (self.arrX or 0) - (offsetX or 0), (self.arrY or 0) - (offsetY or 0), self.arrW or 0, self.arrH or 0
    gfx.dest = drawTarget 
    if self.axis == 'y' then -- rows
      local n = math.floor(h/scaleMult) -- work on sub-pixels at HiDPI so its still one strip per pixel when its scaled back up again. Maybe swap this.
      for i = 0, n-1 do
        local col, colB = props.colAt(i, n)
        paintRect(x, y + i*scaleMult, w, scaleMult, col, colB, 0) -- a colB ramps across the row
      end
    else -- columns
      local n = math.floor(w/scaleMult) -- work on sub-pixels at HiDPI so its still one strip per pixel when its scaled back up again. Maybe swap this.
      for i = 0, n-1 do
        local col, colB = props.colAt(i, n)
        paintRect(x + i*scaleMult, y, scaleMult, h, col, colB, 90) -- a colB ramps down the column
      end
    end
  end
  return fill
end


---------- POPULATE ----------


function populate()

  scriptBGcol = {51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100),51*(scriptBGbrightness.value/100)}
  if canvas then canvas:purge() end

  canvas = El:rect{parent = 'none',scaledW=gfx.w, scaledH=gfx.h, minW=winW, minH=winH, innerPadding = 0, excludeFromDirtyZone=true, ignoreParentClippedHidden=true, -- its not this that draws scriptBGcol, that's a compositing fiddle.
    onGfxResize = function()
      canvas.scaledW, canvas.scaledH = math.floor(gfx.w), math.floor(gfx.h)
      doArrange = true
    end
    }

  userPaletteCols = userPaletteCols or {}
  swatchPicker = swatchPicker or {}

  function swatchPicker.arm(onPicked)
    swatchPicker.armed, swatchPicker.onPicked = true, onPicked
    cursorOverride = function(el)
      if el and el.pickableCol then return curEyedropperFilled end
      return curEyedropper
    end
    applyCursor()
    addClickWatch('swatchPicker', function(hit) if not (hit and hit.pickableCol) then swatchPicker.cancel() end end) -- click away cancels the swatchPicker
  end

  function swatchPicker.cancel()
    swatchPicker.armed, swatchPicker.onPicked, cursorOverride = nil, nil, nil
    applyCursor()
    removeClickWatch('swatchPicker')
  end

  function swatchPicker.pick(col)
    local onPicked = swatchPicker.onPicked -- hold on to it, cancel is about to clear it
    swatchPicker.cancel()
    if onPicked then
      onPicked({col[1], col[2], col[3]})
      if gfx.mouse_cap&8 == 8 then swatchPicker.arm(onPicked) end -- shift is down, stay armed for more
    end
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
    local dir, fileNames, i, allPalettes = slashFix(script_path), {}, 0, {}
    local fileName = reaper.EnumerateFiles(dir, i)
    while fileName do -- fill fileNames with the ...er... file names
      if fileName:match('^palettes_.*%.txt$') then fileNames[#fileNames+1] = fileName end
      i = i + 1
      fileName = reaper.EnumerateFiles(dir, i)
    end

    for _, fileName in ipairs(fileNames) do -- read each file and append its content to a single table of all the palettes, then return that
      local path = slashFix(script_path..'/'..fileName)
      for _, palette in ipairs(palettesFromFile(path)) do allPalettes[#allPalettes+1] = palette end
    end
    return allPalettes
  end

  local textCol, divCol = {180,180,180}, {80,80,80}
  
  
  --PaintPanel--

  local panelPad = 12
  local saveAnchor = -54 -- disatnce of the top of the save buton section above the bottom of the canvas
  paintPanel = El:rect{parent=canvas, x=0, y=0, w=122, h=0, b={toEdge, canvas, 'bottom', 1}, col=scriptBGcol, interactive=false, excludeFromDirtyZone=true, innerPadding=panelPad}

  if not palettes then palettes = loadPalettes() end
  local paletteIdx = 1
  for i, palette in ipairs(palettes) do if palette.name == selectedPaletteName.value then paletteIdx = i end end
  local fileCols = palettes[paletteIdx] and palettes[paletteIdx].cols or {}

  local paletteFurniture = 4*panelPad + 20 + 14 -- the total height of everything that isn't one of the two palettes.
  local function paletteRows(slotH, slotPad) -- returns how many rows of swatches of given size can fit in this height
    local budget = math.max(math.floor(gfx.h)/scaleMult, winH) + saveAnchor - paletteFurniture
    return math.floor((budget - 2*slotPad)/(slotH + slotPad))
  end
  
  local fit 
  for _, dims in ipairs({{w=30, h=20, pad=2, perRow=3}, {w=22, h=15, pad=2, perRow=4}, {w=18, h=12, pad=1, perRow=5}}) do -- check diminsihingly small swatch sizes to see if everything will fir in the palettes
    fit = dims
    fit.rows = paletteRows(fit.h, fit.pad)
    local fileRows = math.min(math.ceil(#fileCols/fit.perRow), fit.rows - 1) -- always save am ectra row for the the user palette + button
    local userRows = fit.rows - fileRows
    fit.fileH, fit.userH = fileRows*(fit.h + fit.pad) + fit.pad, userRows*(fit.h + fit.pad) + fit.pad
    fit.userSlots = userRows*fit.perRow
    if fit.userSlots >= #userPaletteCols + 1 then break end -- everything fits, we're done
  end

  local function makeSwatches(container, cols, removable) -- fill the swatches. removable=true lets a ctrl+rightClick delete a swatch
    for i, col in ipairs(cols) do
      El:colSwatch{parent=container, w=fit.w, h=fit.h, col=col,
        onRightClick = removable and function(self) table.remove(cols, i); doPopulate = true end or nil }
    end
  end

  if #palettes > 0 then
    local paletteOptions = {}
    selectedPaletteName.value = palettes[paletteIdx].name
    for i, palette in ipairs(palettes) do
      paletteOptions[i] = {title=palette.name, value=palette.name,
        fillSubRow = function(container) -- function to fill the strip under the name with this palette's colours, if fillSubRow exists in values[i].subRow it as called per-row when the dropdown is built
          local rectW = container.w / #palette.cols
          for j, col in ipairs(palette.cols) do El:rect{parent=container, x=(j-1)*rectW, y=0, w=rectW, h=container.h, col=col, interactive=false} end
        end }
    end

    El:dropDown{parent=paintPanel, flow=true, x=0, y=0, w=98, h=20, text={col=textCol}, values=paletteOptions, value=selectedPaletteName, selectedIndex=paletteIdx, ignoreParentClippedHidden=true,
      dropStyle = dropStyle_1, subRowH=10, subRowGapY=-6,
      onChange = function(index) selectedPaletteName.value = palettes[index].name; doPopulate = true end }
    local filePalette = El:rect{parent=paintPanel, flow=true, x=0, y=0, w=0, h=fit.fileH, r={toEdge, paintPanel, 'right', 1}, col={0,0,255,0}, innerPadding=fit.pad}
    makeSwatches(filePalette, fileCols)
    
  end

  El:rect{parent=paintPanel, flow=true, w=98, y=0, h=14, text={style=3, align=4, str='User Palette', col=textCol, wrap=true}, col=scriptBGcol, interactive=false}
  local function addToUserPalette(col) -- what an armed eyedropper does with the colour it picks
    for _, c in ipairs(userPaletteCols) do if c[1]==col[1] and c[2]==col[2] and c[3]==col[3] then return end end -- already got that one
    userPaletteCols[#userPaletteCols+1] = col
    doPopulate = true
  end

  local userPalette = El:rect{parent=paintPanel, flow=true, x=0, y=0, w=0, h=fit.userH, r={toEdge, paintPanel, 'right', 1}, col={0,0,255,0}, innerPadding=fit.pad}
  makeSwatches(userPalette, userPaletteCols, true) -- make the swatches, true allows rightClick to delete a swatch.

  local addSwatch = El:primitive{parent=userPalette, shape='roundRect', shapeRounding=4, flow=true, w=fit.w, h=fit.h, col={90,90,90}, interactive=false }
  addSwatch.inner = El:primitive{parent=addSwatch, x=1,y=1,shape='roundRect', shapeRounding=4, flow=true, w=fit.w-2, h=fit.h-2, col=scriptBGcol,
    text={style=3, align=5, str='+', col=textCol, wrap=true, mouseOverCol={220,220,220}},
    onMouseDown = function(self) swatchPicker.arm(addToUserPalette) end }

  for i = #userPaletteCols + 2, fit.userSlots do -- the +2 counts the addSwatch, then fill the rest of the rows with blanks
    local blank = El:primitive{parent=userPalette, shape='roundRect', shapeRounding=4, flow=true, w=fit.w, h=fit.h, col={35,35,35}, interactive=false}
    El:primitive{parent=blank, x=1, y=1, shape='roundRect', shapeRounding=4, flow=true, w=fit.w-2, h=fit.h-2, col=scriptBGcol, interactive=false}
  end

  canvas.onGfxResize = appendToFunc(canvas.onGfxResize, function() if paletteRows(fit.h, fit.pad) ~= fit.rows then doPopulate = true end end) -- a different number of rows will now fit, repopulate

  local saveButton = El:rect{parent=paintPanel, w=98, y=saveAnchor, t={toEdge, paintPanel, 'parentBottom', 1}, h=30, col=scriptBGcol, interactive=false}
  El:button{parent=saveButton, flow=true, x=0, y=0, w=30, h=30, img='save', toolTip='Save palette to file',
    onMouseDown = function(self) -- write the User Palette into palettes_user.txt as a named palette
      if #userPaletteCols == 0 then reaper.ShowMessageBox('Nothing to save.\n\nPick some colours with the + button.', 'User Palette is empty', 0); return end
      local path = slashFix(script_path..'/palettes_user.txt')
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
  El:rect{parent=saveButton, flow=true, x=0, y=2, w=66, h=28, col={0,255,0,0}, text={str='Save User Palette', style=2, align=4, wrap=true, col=textCol} }

  
  --PickerPanel--

  if saturationBrightness == nil then saturationBrightness = 1 end -- otherwise its hue saturation
  local pickedH, pickedS, pickedBright = RGBtoHSB(pickedCol[1],pickedCol[2],pickedCol[3])
  pickedColHSB = {h=pickedH, s=pickedS, bright=pickedBright}
  local pickerPad = 12 -- pickerPanel's innerPadding: the gap between its flow rows, and the margin its anchored children have to allow for
  pickerPanel = El:rect{parent=canvas, flow=true, x=-pickerPad, w=0, r={toEdge, canvas, 'right', 1}, h=0, b={toEdge, canvas, 'bottom', 1}, col=scriptBGcol, innerPadding=pickerPad, interactive=false} -- fills whatever the canvas has left to the right of paintPanel

  local wheelBgCol = {36,36,36}
  local gutter = 4 -- uniform space all this
  local pickedColOkH, sideWheelW, readoutsW, botWheelH, sbToggleH = 75, 48, 100, 22, 14
  local belowPickerH = sbToggleH + pickedColOkH + 3*pickerPad
  local rightOfPickerW = readoutsW + 2*pickerPad
  if saturationBrightness == 0 then rightOfPickerW = rightOfPickerW + sideWheelW + pickerPad end

  function setPickedHSB(h, s, bright)
    local oldH, oldS, oldBright = pickedColHSB.h, pickedColHSB.s, pickedColHSB.bright
    pickedColHSB.h, pickedColHSB.s, pickedColHSB.bright = h%360, math.Clamp(s,0,1), math.Clamp(bright,0,1) -- hue just goes round and round
    pickedCol[1], pickedCol[2], pickedCol[3] = HSBtoRGB(pickedColHSB.h, pickedColHSB.s, pickedColHSB.bright)
    pickedSwatch:addToDirtyZone()
    El:refreshAdjSwatches()
    El:refreshReadouts()
    if (saturationBrightness==1 and pickedColHSB.h~=oldH) or (saturationBrightness==0 and pickedColHSB.bright~=oldBright) then picker:addToDirtyZone() end 
    if saturationBrightness==0 and (pickedColHSB.h~=oldH or pickedColHSB.s~=oldS) then brightBar:addToDirtyZone() end
    if saturationBrightness==1 and pickedColHSB.s~=oldS then hueBar:addToDirtyZone() end -- it paints its hues at the picked saturation, and only exists in that mode
    if pickedColHSB.h ~= oldH or pickedColHSB.s ~= oldS or pickedColHSB.bright ~= oldBright then doArrange = true end
  end

  local function mouseFraction(el) -- returns mouse xy as 0-1 of their distance through this el's wh
    return math.Clamp((gfx.mouse_x - (el.arrX or 0))/(el.arrW or 1), 0, 1), math.Clamp((gfx.mouse_y - (el.arrY or 0))/(el.arrH or 1), 0, 1)
  end

  local function pickOrSet(h, s, bright) -- change the picked col, or fill the armed eyedropper
    if swatchPicker.armed then swatchPicker.pick({HSBtoRGB(h, s, bright)}) else setPickedHSB(h, s, bright) end
  end

  local function pickerFraction() -- returns mouse xy as 0-1 of their distance through the picker
    if saturationBrightness == 0 then return pickedColHSB.h/360, 1 - pickedColHSB.s end
    return pickedColHSB.s, 1 - pickedColHSB.bright
  end

  if saturationBrightness == 1 then -- and hue as its own wheel
    hueBG = El:primitive{parent=pickerPanel, x=0, y=0, h=-(belowPickerH + botWheelH), b={toEdge, pickerPanel, 'bottom', 1}, w=sideWheelW, shape='roundRect', innerPadding=gutter, shapeRounding=gutter, flow=true, col=wheelBgCol} 
    hueDrag = El:dragWheel{parent=hueBG, h=-gutter, w=20, flow=true, b={toEdge, hueBG, 'bottom', 1},
      onMouseDown = function(self) if not dragStart then self.dragFrom = pickedColHSB.h end end,
      onDrag = function(dX, dY, self) setPickedHSB(self.dragFrom - dY*360/self.dragSpan, pickedColHSB.s, pickedColHSB.bright) end }
    hueBar = El:stripFill{parent=hueBG, w=16, h=-gutter, b={toEdge, hueBG, 'bottom', 1}, flow=true, col={0,255,0}, axis='y', pickableCol=true, repeatMouseDown=true, colAt = function(i, n) return {HSBtoRGB(360-360*i/n, pickedColHSB.s, pickedColHSB.bright)} end,
      onMouseDown = function(self)
        local _, downBar = mouseFraction(self)
        local hue = 360 - downBar*360
        if swatchPicker.armed then swatchPicker.pick({HSBtoRGB(hue, pickedColHSB.s, 1)})
        else setPickedHSB(hue, pickedColHSB.s, pickedColHSB.bright) end
      end }
    hueMark = El:rect{parent=hueBar, x=0, w=16, h=1, flow=true, col={255,255,255,150}, interactive=false,
      onArrange = function(self) self.arrY = (self.parent.arrY or 0) + toNearestPixel(((360-pickedColHSB.h)/360) * ((self.parent.arrH or 0) - scaleMult)) end }
      El:rect{parent=hueMark, x=0, y=-1, w=16, h=1, col={0,0,0,80}, interactive=false, ignoreParentClippedHidden=true}
  end

  satBG = El:primitive{parent=pickerPanel, x=0, y=0, h=-belowPickerH, b={toEdge, pickerPanel, 'bottom', 1}, w=-rightOfPickerW, r={toEdge, pickerPanel, 'right', 1}, shape='roundRect', shapeRounding=gutter, innerPadding=gutter, flow=true, col=wheelBgCol} -- takes all the slack in the window; everything else here has a size of its own
  picker = El:stripFill{parent=satBG, flow=true, w=-gutter, r={toEdge, satBG, 'right', 1}, h=-(botWheelH + gutter), b={toEdge, satBG, 'bottom', 1}, col={0,255,0}, axis='x', pickableCol=true, repeatMouseDown=true,
    colAt = function(i, w)
      local startCol = {HSBtoRGB(pickedColHSB.h,i/w,1)}
      local endCol = {HSBtoRGB(pickedColHSB.h,i/w,0)}
      if saturationBrightness==0 then -- then its its hue saturation, brightness as its own wheel
        startCol, endCol = {HSBtoRGB(360*i/w,1,pickedColHSB.bright)}, {HSBtoRGB(360*i/w,0,pickedColHSB.bright)}
      end
      return startCol, endCol
    end,
    onMouseDown = function(self)
      local acrossPicker, downPicker = mouseFraction(self)
      if saturationBrightness==0 then pickOrSet(360*acrossPicker, 1 - downPicker, pickedColHSB.bright)
      else pickOrSet(pickedColHSB.h, acrossPicker, 1 - downPicker) end
    end }
  pickLineH = El:rect{parent=picker, x=0, w=0, r={toEdge, picker, 'right', 1}, h=1, col={255,255,255,120}, interactive=false,
    onArrange = function(self) local _, down = pickerFraction(); self.arrY = (self.parent.arrY or 0) + toNearestPixel(down * ((self.parent.arrH or 0) - scaleMult)) end }
  pickLineV = El:rect{parent=picker, x=0, w=1, b={toEdge, picker, 'bottom', 1}, col={255,255,255,120}, interactive=false,
    onArrange = function(self) local across = pickerFraction(); self.arrX = (self.parent.arrX or 0) + toNearestPixel(across * ((self.parent.arrW or 0) - scaleMult)) end }
  satDrag = El:dragWheel{parent=satBG, y=-(botWheelH + gutter), t={toEdge, satBG, 'parentBottom', 1}, h=botWheelH - gutter, w=-gutter, r={toEdge, satBG, 'right', 1},
    onMouseDown = function(self) if not dragStart then self.dragFrom = (saturationBrightness==0) and pickedColHSB.h or pickedColHSB.s end end,
    onDrag = function(dX, dY, self)
      if saturationBrightness==0 then setPickedHSB(self.dragFrom + dX*360/self.dragSpan, pickedColHSB.s, pickedColHSB.bright)
      else setPickedHSB(pickedColHSB.h, self.dragFrom + dX/self.dragSpan, pickedColHSB.bright) end
    end }

  if saturationBrightness == 0 then -- then its its hue saturation, brightness as its own wheel
    brightBG = El:primitive{parent=pickerPanel, x=0, y=0, h=-(belowPickerH + botWheelH), b={toEdge, pickerPanel, 'bottom', 1}, w=sideWheelW, shape='roundRect', innerPadding=gutter, shapeRounding=gutter, flow=true, col=wheelBgCol} 
    brightBar = El:stripFill{parent=brightBG, flow=true, w=16, h=-gutter, b={toEdge, brightBG, 'bottom', 1}, col={0,255,0}, axis='y', pickableCol=true, repeatMouseDown=true,
      colAt = function(i, n) return {HSBtoRGB(pickedColHSB.h,pickedColHSB.s,1-(i/n))} end,
      onMouseDown = function(self) local _, downBar = mouseFraction(self); pickOrSet(pickedColHSB.h, pickedColHSB.s, 1 - downBar) end }
    brightMark = El:rect{parent=brightBar, x=0, w=16, h=1, flow=true, col={255,255,255,140}, interactive=false,
      onArrange = function(self) self.arrY = (self.parent.arrY or 0) + toNearestPixel((1-pickedColHSB.bright) * ((self.parent.arrH or 0) - scaleMult)) end }
      El:rect{parent=brightMark, x=0, y=-1, w=16, h=1, col={0,0,0,100}, interactive=false, ignoreParentClippedHidden=true}
    brightDrag = El:dragWheel{parent=brightBG, h=-gutter, b={toEdge, brightBG, 'bottom', 1}, w=20, flow=true,
      onMouseDown = function(self) if not dragStart then self.dragFrom = pickedColHSB.bright end end,
      onDrag = function(dX, dY, self) setPickedHSB(pickedColHSB.h, pickedColHSB.s, self.dragFrom - dY/self.dragSpan) end }
  end
  
  
    
  
    
    
  readoutsBox = El:rect{parent=pickerPanel, x=0, y=0, w=readoutsW, h=220, flow=true, col={200,100,100,0}, interactive=false}
  local readoutProps = {parent=readoutsBox, y=0, w=40, h=26, flow=true, col=scriptBGcol, decimals=0, valMin=0, mouseOverCursor=curIbeam, text={style=4, align=6, col={190,190,190}}} 
  local labelProps = {parent=readoutsBox, x=0, w=60, h=26, flow=true, col=scriptBGcol, text={style=1, align=4, col={140,140,140}, padding=0}}
  local colReadouts = {}

  local function shownValue(readout)
    local inRange = math.Clamp(readout.readValue(), readout.valMin, readout.valMax)
    return tonumber(string.format('%.'..readout.decimals..'f', inRange))
  end

  function El:refreshReadouts()
    for _, readout in ipairs(colReadouts) do
      readout.value.value = shownValue(readout); readout:onValueChange()
    end
  end

  function El:colReadout(props)
    for k, v in pairs(readoutProps) do if props[k] == nil then props[k] = v end end
    if props.text then for k, v in pairs(readoutProps.text) do if props.text[k] == nil then props.text[k] = v end end end
    props.value = {value=shownValue(props)} -- El:readout needs value to be {value= }
    props.onMouseDown = function(self) self:doubleClick() end -- just do it immeduately on single click
    local function makeLabel(y)
      local labelEl = {text=props.labelText or {}, w=props.labelW, y=y}
      labelEl.text.str = props.label
      for k, v in pairs(labelProps.text) do if labelEl.text[k] == nil then labelEl.text[k] = v end end
      for k, v in pairs(labelProps) do if labelEl[k] == nil then labelEl[k] = v end end
      self:rect(labelEl)
    end

    if props.labelFirst then makeLabel(props.y); props.y = 0 end
    local readout = self:readout(props)
    readout.doubleClick = appendToFunc(readout.doubleClick, function(self)
      if self.value.value ~= shownValue(self) then self.applyValue(self.value.value) end
    end)
    colReadouts[#colReadouts+1] = readout
    if not props.labelFirst then makeLabel() end
    return readout
  end

  readoutR = El:colReadout{label='RED', y=6, valMax=255, readValue=function() return pickedCol[1] end, applyValue=function(v) setPickedHSB(RGBtoHSB(v, pickedCol[2], pickedCol[3])) end} 
  readoutG = El:colReadout{label='GREEN', valMax=255, readValue=function() return pickedCol[2] end, applyValue=function(v) setPickedHSB(RGBtoHSB(pickedCol[1], v, pickedCol[3])) end}
  readoutB = El:colReadout{label='BLUE', valMax=255, readValue=function() return pickedCol[3] end, applyValue=function(v) setPickedHSB(RGBtoHSB(pickedCol[1], pickedCol[2], v)) end}
  readoutH = El:colReadout{label='Hue', y=16, valMax=360, readValue=function() return pickedColHSB.h end, applyValue=function(v) setPickedHSB(v, pickedColHSB.s, pickedColHSB.bright) end}
  readoutS = El:colReadout{label='Saturation', valMax=100, readValue=function() return pickedColHSB.s*100 end, applyValue=function(v) setPickedHSB(pickedColHSB.h, v/100, pickedColHSB.bright) end}
  readoutBright = El:colReadout{label='Brightness', valMax=100, readValue=function() return pickedColHSB.bright*100 end, applyValue=function(v) setPickedHSB(pickedColHSB.h, pickedColHSB.s, v/100) end}
  
  readoutHex = El:colReadout{label='#', labelFirst=true, labelW=18, labelText={wrap=true, align=6},  y=16, w=82, text={align=4}, valMax=0xFFFFFF, 
    readValue = function() return pickedCol[1]*65536 + pickedCol[2]*256 + pickedCol[3] end,
    displayStr = function(v) return string.format('%06X', v) end,
    applyValue = function(v) setPickedHSB(RGBtoHSB((v>>16)&255, (v>>8)&255, v&255)) end,
    doubleClick = function(self) -- special hax stuff
      local ok, input = reaper.GetUserInputs('Enter Hex value', 1, 'Hex colour (RRGGBB):', string.format('%06X', self.value.value))
      if not ok then return end
      local hex = tonumber((input:gsub('[#%s]','')), 16)
      if hex then self.value.value = math.Clamp(hex, self.valMin, self.valMax) end
    end }
  
    
    
    
  sbToggle = El:rect{parent=pickerPanel, cH={toCenter, satBG, 'centerH'}, h=sbToggleH, w=200, flow=true, col=scriptBGcol, interactive=false} -- flows onto its own row, but centred under the picker rather than sat at the row's start
  El:rect{parent=sbToggle, flow=true, x=0, y=0, w=86, h=14, col={0,255,0,0}, text={str='HUE / SAT', style=1, align=2, wrap=true, col=textCol} }
  El:toggleValueButton{parent=sbToggle, x=0, y=0, flow=true, w=28, h=14, img='switch_thin_lr',
    getValue = function(self) return saturationBrightness end,
    onToggle = function(self, currentValue)
      if currentValue==1 then saturationBrightness=0 else saturationBrightness=1 end
      doPopulate = true
    end
    }
  El:rect{parent=sbToggle, flow=true, x=0, y=0, w=86, h=14, col={0,255,0,0}, text={str='SAT / BRIGHT', style=1, align=4, wrap=true, col=textCol} }
  
    

  -- Picked Col and its adjacent swatches --
  

  local function variationHSB(swatch) -- vary HSB by the swatch.hueOffset and/or swatch.brightMult, while also doing the 'drop saturation if full brightness' thing
    local s, bright = pickedColHSB.s, pickedColHSB.bright * swatch.brightMult
    if bright>1 then s, bright = s*(2-bright), 1 end
    return pickedColHSB.h + swatch.hueOffset, s, bright
  end
  
  local adjSwatches = {}
  function El:refreshAdjSwatches()
    for _, swatch in ipairs(adjSwatches) do
      swatch.col[1], swatch.col[2], swatch.col[3] = HSBtoRGB(variationHSB(swatch))
      swatch:addToDirtyZone()
    end
  end

  function El:adjSwatch(props)
    props.col = {}
    local swatch = self:colSwatch(props)
    adjSwatches[#adjSwatches+1] = swatch
    return swatch
  end


  -- 19x21 swatches, 2px apart, in 40 wide wings, everything 67 tall: a frozen golden ratio derivation from the section's 200 width

  pickedColOk =  El:primitive{parent=pickerPanel, cH={toCenter, satBG, 'centerH'}, y=-(pickedColOkH + 2*pickerPad), t={toEdge, pickerPanel, 'parentBottom', 1}, h=pickedColOkH, w=200, ignoredByFlow=true, innerPadding=gutter, shape='roundRect', shapeRounding=4, col=wheelBgCol, interactive=false} -- hangs off the bottom of the panel, one pickerPad up (the other is the innerPadding arrange has already added)
  
  lAdjWing = El:primitive{parent=pickedColOk, h=67, w=40, flow=true, col={0,120,120,0}, interactive=false}
  shade60 = El:adjSwatch{parent=lAdjWing, x=0, y=0, h=21, w=19, hueOffset=0, brightMult=0.6, toolTip='Shade -40'}
  shade80 = El:adjSwatch{parent=lAdjWing, x=2, y=0, h=21, w=19, hueOffset=0, brightMult=0.8, toolTip='Shade -20'}
  analogous310 = El:adjSwatch{parent=lAdjWing, x=0, y=2, h=21, w=19, hueOffset=-50, brightMult=1, toolTip='Analogous -50°'}
  analogous335 = El:adjSwatch{parent=lAdjWing, x=2, y=0, h=21, w=19, hueOffset=-25, brightMult=1, toolTip='Analogous -25°'}
  triadic1 = El:adjSwatch{parent=lAdjWing, x=0, y=2, h=21, w=19, hueOffset=120, brightMult=1, toolTip='Triadic 1'}
  triadic2 = El:adjSwatch{parent=lAdjWing, x=2, y=0, h=21, w=19, hueOffset=240, brightMult=1, toolTip='Triadic 2'}
  
  pickedSwatch = El:colSwatch{parent=pickedColOk, x=2-gutter, h=67, w=108, col=pickedCol, mouseOverCursor=false, onClick = function() end } -- just a display of the picked colour; OK is what returns it
  
  rAdjWing = El:primitive{parent=pickedColOk, x=2-gutter, h=67, w=40, flow=true, col={0,120,120,0}, interactive=false}
  shade120 = El:adjSwatch{parent=rAdjWing, x=0, y=0, h=21, w=19, hueOffset=0, brightMult=1.2, toolTip='Shade +20'}
  shade140 = El:adjSwatch{parent=rAdjWing, x=2, y=0, h=21, w=19, hueOffset=0, brightMult=1.4, toolTip='Shade +40'}
  analogous25 = El:adjSwatch{parent=rAdjWing, x=0, y=2, h=21, w=19, hueOffset=25, brightMult=1, toolTip='Analogous +25°'}
  analogous50 = El:adjSwatch{parent=rAdjWing, x=2, y=0, h=21, w=19, hueOffset=50, brightMult=1, toolTip='Analogous +50°'}
  complementary = El:adjSwatch{parent=rAdjWing, x=0, y=2, h=21, w=40, hueOffset=180, brightMult=1, toolTip='Complementary'}
  El:refreshAdjSwatches()
  
  -- shadow bits--
  local shadowNone, shadowFull = {wheelBgCol[1],wheelBgCol[2],wheelBgCol[3],0}, {wheelBgCol[1],wheelBgCol[2],wheelBgCol[3],100}
  El:rect{parent=lAdjWing, x=10, y=0, w=11, h=67, col=shadowNone, colB=shadowFull, deg=0, interactive=false}
  El:rect{parent=lAdjWing, x=29, y=0, w=11, h=67, col=shadowNone, colB=shadowFull, deg=0, interactive=false}
  El:rect{parent=rAdjWing, x=0, y=0, w=11, h=67, col=shadowFull, colB=shadowNone, deg=0, interactive=false}
  El:rect{parent=rAdjWing, x=19, y=0, w=11, h=44, col=shadowFull, colB=shadowNone, deg=0, interactive=false}
 
  local okCancelW, buttonH, buttonW = 101, 34, 97
  okCancelBox = El:rect{parent=pickerPanel, x=-(okCancelW + 2*pickerPad), l={toEdge, pickerPanel, 'parentRight', 1}, y=-(pickedColOkH + 2*pickerPad), t={toEdge, pickerPanel, 'parentBottom', 1}, w=okCancelW, h=pickedColOkH, ignoredByFlow=true, innerPadding=2, col=wheelBgCol, interactive=false} -- pinned to the panel's bottom right corner, so it doesn't need a nudge for either mode
  El:primitive{parent=okCancelBox, shape='roundRect', shapeRounding=4, h=buttonH, w=buttonW, flow=true, col=scriptBGcol, mouseOverCol={80,80,80}, text={style=3, align=5, str='OK', col={255,255,255,180}, mouseOverCol={255,255,255,255}},
    onMouseDown = function(self) colPickAnswer(pickedCol) end}
  El:primitive{parent=okCancelBox, shape='roundRect', shapeRounding=4, h=buttonH, w=buttonW, flow=true, col=scriptBGcol, mouseOverCol={80,80,80}, text={style=3, align=5, str='Cancel', col={255,255,255,180}, mouseOverCol={255,255,255,255}},
    onMouseDown = function(self) colPickAnswer(nil) end}
    

  doArrange = true
  justPopulated = true

end -- end populate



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

function mouseDrag(self) -- returns x/y drag relative to the location when it started
  local gearing = (gfx.mouse_cap&4 == 4) and 0.25 or 1 -- ctrl
  if dragStart == nil then dragStart = {x=gfx.mouse_x, y=gfx.mouse_y, gearedDraggedX=0, gearedDraggedY=0, gearing=gearing} end
  if gearing ~= dragStart.gearing then -- gearing just changed, accumulate how far we've got an now measure from here
    dragStart.gearedDraggedX = dragStart.gearedDraggedX + (gfx.mouse_x - dragStart.x)*dragStart.gearing
    dragStart.gearedDraggedY = dragStart.gearedDraggedY + (gfx.mouse_y - dragStart.y)*dragStart.gearing
    dragStart.x, dragStart.y, dragStart.gearing = gfx.mouse_x, gfx.mouse_y, gearing
  end
  local dX = dragStart.gearedDraggedX + (gfx.mouse_x - dragStart.x)*gearing
  local dY = dragStart.gearedDraggedY + (gfx.mouse_y - dragStart.y)*gearing
  return dX/scaleMult, dY/scaleMult --divide by scaleMult because all calculations are at 100%
end



function runloop()

  c=gfx.getchar()
  isCap = gfx.mouse_cap&1
  if gfx.mouse_cap&2>0 then isCap = 2 end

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
        local x, y, w, h = k.arrX or k.x or 0, k.arrY or k.y or 0, k.arrW or k.w or 0, k.arrH or k.h or 0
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
      if activeMouseElement then activeMouseElement:mouseUp() end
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

      if isCap == 2 and mouseCapOld == 0 and activeMouseElement.onMouseDownRight then -- the press itself, not the frames while it's held
        activeMouseElement:onMouseDownRight()
      end

    end

    mouseXold, mouseYold, mouseCapOld = gfx.mouse_x, gfx.mouse_y, isCap
  end

  nowTime = reaper.time_precise()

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
    dirtyZoneTheWholeBlock()
    gfxWold, gfxHold = gfx.w, gfx.h
  end

  -- change in screen DPI
  if gfx.ext_retina ~= ext_retinaOld or ext_retinaOld == nil then
    local nScale = 1
    if gfx.ext_retina > 1.33 then nScale = 1.5 end
    if gfx.ext_retina > 1.66 then nScale = 2 end
    setScale(nScale)
    if ext_retinaOld ~= nil then -- DPI has changed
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
    populate()
    doPopulate = nil
    doArrange = true
  end
  

  if doArrange == true then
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
    doArrange = false
  end



  if dirtyZones or doComposite then -- then draw something.

   if dirtyZones then -- ooh you dirty buffer

    local bufferResized = false
    for db in pairs(els) do -- db is the drawBlock number / buffer index, which is the first level of [els]
      local _, _, expW, expH = MinMaxRectToXYWH(wholeBlockRect(db)) -- this block's bounding element WH
      local curW, curH = gfx.getimgdim(db)
      local sizeChanged = expW>0 and expH>0 and (curW ~= expW or curH ~= expH) -- buffer is new (cur 0x0) or wrong size
      if sizeChanged or (justPopulated and expW>0 and expH>0) then -- (re)allocate if needed, and in either case fully clear the buffer
        if sizeChanged then gfx.setimgdim(db, expW, expH) end
        gfx.dest = db
        gfx.muladdrect(0, 0, expW, expH, 0,0,0,0, 0,0,0,0) -- wipe the whole buffer to transparent, because undrawn bits were showing crap
        gfx.dest = drawTarget
        bufferResized = true
      end
    end
    if bufferResized or justPopulated then dirtyZoneTheWholeBlock() end -- dirty everything so the background + all els repaint across the freshly-cleared buffers
    justPopulated = nil -- done, clear that



    for db, dz in pairs(dirtyZones) do  -- db is the index of each drawBlock, dz is the table of dirtyZone coordinates

      local dzX, dzY, dzW, dzH = MinMaxRectToXYWH(dz)
      gfx.setimgdim(buffIdx.dirtyZone, dzW, dzH)
      drawTarget = buffIdx.dirtyZone

      if els[db] then
        for i, el in ipairs(els[db]) do
          if el.draw and el.offStage~=true then

            local ex, ey, ew, eh = el.arrX or el.x or 0, el.arrY or el.y or 0, el.arrW or el.w or 0, el.arrH or el.h or 0
            local drawEl = false
            if ew>0 and eh>0 then drawEl = hasOverlap(ex, ey, ew, eh, dz) end -- if this element has size and hasOverlap returns tue, then its involved - yes to draw it
            if drawEl then el:draw(dzX, dzY) end -- draw it, with the dirtyZone's x and y as draw offsets
          end
        end
      end

      local bx, by, bw, bh = blockXYWH(db) -- this drawBlock's region (its bounds element, or the whole window)
      local curBufW, curBufH = gfx.getimgdim(db)
      if curBufW~=bw or curBufH~=bh then gfx.setimgdim(db, bw, bh) end -- buffer is the wrong size, fix that

      -- clip the dirtyZone to this block's buffer so we don't blit into the abyss
      local clip = rectIntersection(dz, XYWHtoMinMaxRect(bx, by, bw, bh)) -- interesect the dirtyZone with the drawBlock's true XYWH
      if clip then clip = rectIntersection(clip, XYWHtoMinMaxRect(0, 0, gfx.w, gfx.h)) end -- then intersect that with the script window
      if clip then -- okay there's a real bit, since rectIntersection returns nil if there was no intersection
        local ix, iy, iw, ih = MinMaxRectToXYWH(clip)
        gfx.dest = db
        gfx.muladdrect(ix-bx, iy-by, iw, ih, 0,0,0,0, 0,0,0,0) -- clear just the dirty sub-rect to transparent so the blit below replaces rather than alpha-blends over old pixels (prevents ghosting)
        gfx.a, gfx.mode = 1, 0 -- Doing this because I might have left a mode hanging. I have already removed this once and regretted it. Leave it alone.
        gfx.blit(buffIdx.dirtyZone, 1, 0,
          ix-dzX, iy-dzY, iw, ih,   -- source rect, coordinates are relative to the dirtyZone
          ix-bx,  iy-by,  iw, ih)   -- dest rect, coordinates are relative to the buffer
      end
      gfx.setimgdim(buffIdx.dirtyZone, 0, 0) -- kill that.

    end

   end -- end of `if dirtyZones` element-buffer redraw

    -- Buffers are complete, either unchanged or with new dirtyzones drawn. Composite to screen in order.
    gfx.dest = -1 -- to screen
    drawTarget = -1
    setCol(scriptBGcol)
    gfx.rect(0, 0, gfx.w, gfx.h, 1) -- spaffing scriptBGcol everywhere first
    for db, drawBlock in eachDrawBlockInOrder() do -- iterates the drawBlocks in order, tolerates any that are missing

      if #drawBlock>0 then -- block isn't empty
        local bx,by,bw,bh = blockXYWH(db)
        if bw>0 and bh>0 then -- block might be zero dimension, e.g. if it is offStage, then skip it
          local w, h = gfx.getimgdim(db) -- 0,0 means its buffer was never set
          if not (w==0 and h==0) then gfx.blit(db, 1, 0, 0, 0, bw, bh, bx, by, bw, bh) end -- blit the buffer to the screen
        end
      end
    end

    dirtyZones = nil
    doComposite = nil
  end

  if c >= 0 and not doQuit then reaper.runloop(runloop) end -- doQuit is OK/Cancel closing us; not rescheduling ends the script, which fires the atexit Quit


end


----------------------------

mouseWheelAccum = 0
mouseCapOld = 0
doScaleDimensions = true
doArrange = true
doPopulate = true -- the runloop builds everything on its first pass

runloop()


function Quit()
  if not colPickAnswered then reaper.SetExtState(colPickExtState, 'result', 'cancelled', false) end -- window closed not by OK/Cancel, tell the annex
  reaper.SetExtState(colPickExtState, 'userPalette', colsToStr(userPaletteCols or {}), false) -- send the user palette back to the annex using colPickExtState
  d,x,y,w,h=gfx.dock(-1,0,0,0,0)
  reaper.SetExtState(sTitle,"wndw",w,true)
  reaper.SetExtState(sTitle,"wndh",h,true)
  reaper.SetExtState(sTitle,"dock",d,true)
  reaper.SetExtState(sTitle,"wndx",x,true)
  reaper.SetExtState(sTitle,"wndy",y,true)
  if selectedPaletteName.value then reaper.SetExtState(sTitle,'selectedPalette', selectedPaletteName.value, true) end
  reaper.SetExtState(sTitle,'pickedCol', reaper.ColorToNative(pickedCol[1], pickedCol[2], pickedCol[3]), true)
  gfx.quit()
end
reaper.atexit(Quit)
