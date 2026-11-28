-- Frontend witness for the TheXTech package: the project's movie plays inside
-- Chimera's window for a fixed number of steps, then the Game State domain is
-- written out for the tests to compare with the native reference, and the
-- game.* functions are tried against the same bytes.
--
-- The job comes from the file named by MINIHAWK_JOB:
--   frames=<how many steps to advance>   out=<directory for the dump>
--   meta=<path for the result>

local function writeAll(path, data)
	local f = assert(io.open(path, "wb"))
	f:write(data)
	f:close()
end

local meta = {}
local function finish(status, detail)
	local lines = { "status=" .. status, "detail=" .. (detail or "") }
	for k, v in pairs(meta) do
		if k ~= "path" then lines[#lines + 1] = k .. "=" .. tostring(v) end
	end
	table.sort(lines)
	if meta.path then writeAll(meta.path, table.concat(lines, "\n") .. "\n") end
	client.exit()
end

local job = {}
for line in io.lines(os.getenv("MINIHAWK_JOB")) do
	local k, v = line:match("^([^=]+)=(.*)$")
	if k then job[k] = v end
end
meta.path = job.meta

local function body()
	if emu.getcorename() ~= "thextech" then finish("ERROR", "wrong core: " .. tostring(emu.getcorename())) end

	pcall(function() client.speedmode(6400) end)
	pcall(function() client.invisibleemulation(true) end)

	local frames = tonumber(job.frames) or 100
	while emu.framecount() < frames do
		emu.frameadvance()
	end
	meta.frames = emu.framecount()
	meta.lag = emu.lagcount()

	memory.usememorydomain("Game State")
	local size = memory.getcurrentmemorydomainsize()
	local bytes = memory.read_bytes_as_array(0, size, "Game State")
	local chunks = {}
	for i = 1, #bytes do chunks[i] = string.char(bytes[i]) end
	writeAll(job.out .. "/gamestate.bin", table.concat(chunks))

	if game ~= nil and game.list ~= nil then
		local ok, err = pcall(function()
			meta.game_list = #game.list()
			meta.game_x = game.get("Player 1.X")
			-- Player 1.X is 64 bits at a known place: read it back from the bytes
			local off = tonumber(job.x_offset)
			local v = 0
			for i = 8, 1, -1 do v = v * 256 + bytes[off + i] end
			meta.game_x_bytes = v
			meta.game_set = tostring(game.set("Lives", 7))
			meta.game_lives_after_set = game.get("Lives")
			meta.game_unknown = tostring(game.get("No Such Property"))
		end)
		if not ok then meta.game_error = tostring(err) end
	else
		meta.game_list = "absent"
	end

	finish("OK", "")
end

local ok, err = xpcall(body, debug.traceback)
if not ok then
	finish("ERROR", (tostring(err):gsub("%s*\n%s*", " | ")))
end
