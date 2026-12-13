-- Compare document storage backends: lines, gap buffer, piece table.
-- Run: lua benchmarks/document_bench.lua
-- Times are CPU seconds (os.clock), the same machine and same workload for
-- every backend. Averaged over a few repetitions for stability.

local root = (arg and arg[0] or ""):match("^(.*)[/\\]benchmarks[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local document = require("termlib.document")

local function make_text(line_count, line_length)
  local line = string.rep("abcdefghij", math.ceil(line_length / 10))
  local lines = {}
  for i = 1, line_count do
    lines[i] = string.format("%06d ", i) .. line:sub(1, math.max(0, line_length - 7))
  end
  return table.concat(lines, "\n")
end

local text = make_text(1000, 60)
local text10k = make_text(10000, 60)
local text100k = make_text(100000, 60)
local text1m = make_text(1000000, 60)

local function median(results)
  table.sort(results)
  return results[math.floor(#results / 2) + 1]
end

local function measure(iterations, fn)
  local samples = {}
  for _ = 1, iterations do
    local start = os.clock()
    fn()
    samples[#samples + 1] = os.clock() - start
  end
  return median(samples)
end

local BACKENDS = {
  { name = "lines", create = document.lines },
  { name = "gap", create = document.gapbuffer },
  { name = "piece", create = document.piecetable },
  { name = "indexed", create = document.indexed },
}

local results = {}

local function record(label, backend, seconds)
  results[#results + 1] = { label = label, backend = backend, seconds = seconds }
end

local function benchmark_size(label, content, edit_count, line_samples)
  for _, backend in ipairs(BACKENDS) do
    local doc
    local open_time = measure(3, function()
      doc = backend.create(content)
    end)
    record(label .. " open", backend.name, open_time)

    local length = doc:len()
    local export_time = measure(3, function() doc:text() end)
    record(label .. " export", backend.name, export_time)

    local sample_time = measure(3, function()
      for _ = 1, line_samples do
        doc:line((_ * 7919) % math.max(1, doc:line_count()) + 1)
      end
    end)
    record(label .. " line x" .. line_samples, backend.name, sample_time)

    local find_time = measure(3, function() doc:find("000123 ", 1) end)
    record(label .. " find", backend.name, find_time)

    local edit_time = measure(3, function()
      for i = 1, edit_count do
        local offset = (i * 104729) % math.max(1, length - 20)
        doc:insert(offset, "XY")
        doc:delete(offset, 2)
      end
    end)
    record(label .. " " .. edit_count .. " edits", backend.name, edit_time)

    record(label .. " memory KB", backend.name, doc:memory() / 1024)
  end
end

benchmark_size("1k", text, 200, 50)
benchmark_size("10k", text10k, 100, 20)
benchmark_size("100k", text100k, 20, 5)

-- 1M: only open/export for the byte-oriented backends and lines
for _, backend in ipairs(BACKENDS) do
  local doc
  local open_time = measure(2, function() doc = backend.create(text1m) end)
  record("1M open", backend.name, open_time)
  local export_time = measure(2, function() doc:text() end)
  record("1M export", backend.name, export_time)
end

-- table
local labels, order = {}, {}
for _, r in ipairs(results) do
  if not labels[r.label] then
    labels[r.label] = {}
    order[#order + 1] = r.label
  end
  labels[r.label][r.backend] = r.seconds
end

print(string.format("%-22s %12s %12s %12s %12s", "workload", "lines", "gap", "piece", "indexed"))
for _, label in ipairs(order) do
  local row = labels[label]
  if label:match("memory") then
    print(string.format("%-22s %12.0f %12.0f %12.0f %12.0f", label,
      row.lines or 0, row.gap or 0, row.piece or 0, row.indexed or 0))
  else
    print(string.format("%-22s %12.4f %12.4f %12.4f %12.4f", label,
      row.lines or 0, row.gap or 0, row.piece or 0, row.indexed or 0))
  end
end
