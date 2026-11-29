-- Sixty-four cells, eight mapped parameters per cell. Each 48-bit slider packs
-- four 12-bit normalized values; two sliders therefore persist a full cell in
-- the REAPER project without a background script or an external data file.
local lines = {
  "desc:Snapshot Grid (FXDR)",
  "//tags: modulation snapshots FX Device Rack",
}
for slot = 0, 63 do
  for half = 0, 1 do
    lines[#lines + 1] = string.format("slider%d:0<0,281474976710655,1>-Cell %d data %d", slot * 2 + half + 1, slot + 1, half + 1)
  end
end
lines[#lines + 1] = "slider129:0<0,63,1>Snapshot"
for lane = 1, 8 do
  lines[#lines + 1] = string.format("slider%d:0<0,1,0.0001>-Output %d", 129 + lane, lane)
end
lines[#lines + 1] = "in_pin:left input"
lines[#lines + 1] = "in_pin:right input"
lines[#lines + 1] = "out_pin:left output"
lines[#lines + 1] = "out_pin:right output"
lines[#lines + 1] = "@init"
lines[#lines + 1] = "ext_noinit = 1;"
lines[#lines + 1] = "@block"
lines[#lines + 1] = "slot = min(63, max(0, floor(slider129 + 0.5)));"
for lane = 0, 7 do
  local packed = string.format("slider(%d + slot * 2)", 1 + math.floor(lane / 4))
  local divisor = 4096 ^ (lane % 4)
  local output = 130 + lane
  lines[#lines + 1] = string.format("v = floor(%s / %.0f) %% 4096 / 4095;", packed, divisor)
  lines[#lines + 1] = string.format("abs(v - slider%d) > 0.0001 ? (slider%d = v; sliderchange(slider%d));", output, output, output)
end
local hidden = {}
for p = 0, 127 do hidden[p] = true end
for p = 129, 136 do hidden[p] = true end
return {
  id = "snapshot_grid", name = "Snapshot Grid", category = "Modulation",
  description = "Capture and recall 64 cells of eight plug-in parameter values.",
  hidden_params = hidden, view = "snapshots",
  snapshot = { selector = 128, packed_first = 0, output_first = 129, count = 64, channels = 8 },
  jsfx = table.concat(lines, "\n")
}
