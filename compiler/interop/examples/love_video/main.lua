-- LOVE Native video fixture: an Ogg/Theora stream, decoded by the engine's
-- video worker thread, drawn into a canvas and read back.
--
-- The point is not "a video object exists": the check is that decoded pixels
-- reach the canvas (a canvas that stays black would pass a mere API test) and
-- that the stream advances while it plays.  The same source runs under
-- conventional LOVE.
--
-- test.ogv is generated, not third-party content (10 frames, 160x120):
--   ffmpeg -f lavfi -i testsrc2=size=160x120:rate=10:duration=1 \
--     -c:v libtheora -q:v 4 test.ogv
local LOG = "run.log"
local AUTO_FRAMES = tonumber(os.getenv("LOVE_NATIVE_AUTO_FRAMES") or "") or 0
local SAMPLE_AT = 20
-- Mid-run rewind and play again: repeated playback means tell restarts
-- instead of staying stuck (frames can run faster than the one-second clip,
-- so the check is the restart, not that the clip had ended).
local REPLAY_AT = 45

local state = { frames = 0, playing = false, tell = 0, nonblank = false,
  stream_ok = false, error = "", replay = false, tell_before = 0, tell_after = 0 }

function love.load()
  love.window.setTitle("LOVE Native - video")
  local canvas = love.graphics.newCanvas(160, 120)
  state.canvas = canvas
  local ok, err = pcall(function()
    state.video = love.graphics.newVideo("test.ogv")
    state.stream_ok = state.video:getStream() ~= nil
    state.video:play()
    state.playing = state.video:isPlaying()
  end)
  if not ok then state.error = tostring(err):gsub("%s+", " "):sub(1, 120) end
end

function love.update()
  state.frames = state.frames + 1
  if state.video then state.tell = state.video:tell() end
  if state.frames == SAMPLE_AT and state.video then
    -- Draw into the canvas (love.draw also does), then read it back: a
    -- non-black pixel proves that decoded video reached the framebuffer.
    love.graphics.setCanvas(state.canvas)
    love.graphics.clear(0, 0, 0, 1)
    love.graphics.draw(state.video, 0, 0)
    love.graphics.setCanvas()
    local ok, data = pcall(function() return state.canvas:newImageData() end)
    if ok and data then
      for y = 0, data:getHeight() - 1, 8 do
        for x = 0, data:getWidth() - 1, 8 do
          local r, g, b = data:getPixel(x, y)
          if r + g + b > 0.1 then state.nonblank = true end
        end
      end
    end
  end
  if state.frames == REPLAY_AT and state.video then
    state.tell_before = state.video:tell()
    state.video:rewind()
    state.video:play()
  end
  if state.frames == REPLAY_AT + 5 and state.video then
    state.tell_after = state.video:tell()
    state.replay = state.video:isPlaying() and state.tell_after < state.tell_before
  end
  if state.frames >= (AUTO_FRAMES > 0 and AUTO_FRAMES or 90) then
    local fields = {
      ("video=%s"):format(state.video and "yes" or "no"),
      ("stream=%s"):format(tostring(state.stream_ok)),
      ("playing=%s"):format(tostring(state.playing)),
      ("tell=%.2f"):format(state.tell),
      ("nonblank=%s"):format(tostring(state.nonblank)),
      ("replay=%s"):format(tostring(state.replay)),
      ("tell_before=%.2f"):format(state.tell_before),
      ("tell_after=%.2f"):format(state.tell_after),
      ("frames=%d"):format(state.frames),
      ("error=%s"):format(state.error == "" and "none" or state.error:gsub(" ", "_")),
    }
    love.filesystem.write(LOG, table.concat(fields, " ") .. "\n")
    print(table.concat(fields, " "))
    love.event.quit()
  end
end

function love.draw()
  if state.video then love.graphics.draw(state.video, 20, 20) end
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
end
