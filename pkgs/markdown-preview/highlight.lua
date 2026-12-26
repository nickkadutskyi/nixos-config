-- Run by main.mjs in a headless Neovim. Finds the Tree-sitter captures of each
-- code block, and their colors in the light and dark variant of the colorscheme.
local blocks = vim.json.decode(table.concat(vim.fn.readfile(vim.env.PREVIEW_BLOCKS), "\n"))
local aliases = {
    console = "bash",
    js = "javascript",
    jsonc = "json",
    sh = "bash",
    shell = "bash",
    ts = "typescript",
    yml = "yaml",
    zsh = "bash",
}

local function captures(block)
    local list = {}
    local ok, parser = pcall(vim.treesitter.get_string_parser, block.code, aliases[block.lang] or block.lang)
    if not ok or not parser then
        return list
    end
    parser:parse(true)
    parser:for_each_tree(function(tree, language)
        local query = vim.treesitter.query.get(language:lang(), "highlights")
        if not query then
            return
        end
        for id, node in query:iter_captures(tree:root(), block.code) do
            local name = query.captures[id]
            if not name:match("^_") and name ~= "spell" and name ~= "nospell" then
                local _, _, first, _, _, last = node:range(true)
                table.insert(list, { first, last, name .. "." .. language:lang() })
            end
        end
    end)
    return list
end

-- @keyword.function.php falls back to @keyword.function, then to @keyword
local function color(name)
    while name do
        local group = vim.api.nvim_get_hl(0, { name = "@" .. name, link = false })
        if group.fg then
            return { color = ("#%06x"):format(group.fg), italic = group.italic, bold = group.bold }
        end
        name = name:match("^(.*)%.[^.]+$")
    end
end

local spans = vim.tbl_map(captures, blocks)
local colors = {}
for _, background in ipairs({ "light", "dark" }) do
    vim.o.background = background
    if vim.g.colors_name then
        vim.cmd.colorscheme(vim.g.colors_name)
    end
    colors[background] = vim.empty_dict()
    for _, list in ipairs(spans) do
        for _, span in ipairs(list) do
            colors[background][span[3]] = color(span[3])
        end
    end
end

vim.fn.writefile({ vim.json.encode({ spans = spans, colors = colors }) }, vim.env.PREVIEW_COLORS)
vim.cmd("qall!")
