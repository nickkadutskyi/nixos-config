-- Home Manager substitutes these paths; fonts and appearance live in default.nix.
local theme_directory = "@themeDirectory@"
local ssh_agent_claim = "@sshAgentClaim@"

-- Import on demand through Rex's own importer rather than overwriting its
-- private custom-theme database. Run once on each Mac, or after palette edits.
rex.action({
    name = "import_jb_themes",
    title = "Import JB Light and Dark Themes",
    run = function()
        rex.client.queue("client.theme.import", { path = theme_directory .. "/jb-light" })
        rex.client.queue("client.theme.import", { path = theme_directory .. "/jb-dark" })
    end,
})

local function write_screen_file()
    local screen, err = rex.block.call("com.superlogical.terminal", "format", { format = "text" })
    assert(screen, err)
    local temp, temp_err = rex.exec({ "/usr/bin/mktemp", "-d", "-t", "rex-screen" })
    assert(temp, temp_err)
    assert(temp.ok, temp.stderr)
    local path = temp.stdout:gsub("\n$", "") .. "/screen.txt"
    local file, file_err = io.open(path, "w")
    assert(file, file_err)
    assert(file:write(screen.content))
    assert(file:close())
    return path
end

-- Like Ghostty's write_screen_file:paste/open. These actions run on the server
-- and are intended for the local macOS server, not a remote Linux host.
rex.action({
    name = "paste_screen_file",
    title = "Write Screen to File and Paste Path",
    run = function(ctx)
        local path = write_screen_file()
        local result, err = rex.call("block.event", {
            session_id = ctx.session_id,
            block_id = ctx.block_id,
            event = {
                type = "paste",
                payload = { text = "'" .. path:gsub("'", "'\\''") .. "'" },
            },
        })
        assert(result, err)
    end,
})

rex.action({
    name = "open_screen_file",
    title = "Write Screen to File and Open",
    run = function()
        local result, err = rex.exec({ "/usr/bin/open", write_screen_file() })
        assert(result, err)
        assert(result.ok, result.stderr)
    end,
})

-- Typing in a terminal another Mac owns moves the session's SSH agent forward
-- here, but coming back to one this Mac already owns doesn't. The action runs
-- on this Mac, where rex-ssh-agent's forwarder takes the session.
rex.action({
    name = "claim_ssh_agent",
    title = "Forward This Mac's SSH Agent Here",
    keywords = "ssh agent 1password signing forward",
    run = function(ctx)
        assert(ctx.session_id, "no session to forward the SSH agent to")
        local result, err = rex.exec({ ssh_agent_claim, ctx.session_id })
        assert(result, err)
        assert(result.ok, result.stderr)
    end,
})

rex.bind("cmd+ctrl+t", "client.visibility.toggle")
rex.bind("cmd+shift+j", "paste_screen_file")
rex.bind("cmd+alt+shift+j", "open_screen_file")

rex.bind("ctrl+cmd+left", "pane.resize", { direction = "left", amount = 2 })
rex.bind("ctrl+cmd+right", "pane.resize", { direction = "right", amount = 2 })
rex.bind("ctrl+cmd+up", "pane.resize", { direction = "up", amount = 2 })
rex.bind("ctrl+cmd+down", "pane.resize", { direction = "down", amount = 2 })
