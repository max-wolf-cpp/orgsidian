local M = {}
local options
local wrapper
local original

local function compile(line, follow)
    local rules = options

    if not rules then
        return follow(line)
    end

    local Range = require("orgmode.files.elements.range")
    local Date = require("orgmode.objects.date")
    local config = require("orgmode.config")
    local item = line.metadata and line.metadata.agenda_item
    local header = line.tokens[1]
    local line_group = line.hl_group
    local header_group = header and header.hl_group

    if rules.overdue and item and item.headline_date and line_group == "@org.agenda.deadline" then
        if item.headline_date:is_before(Date.today(), "day") then
            line.hl_group = rules.overdue
        end
    end

    if rules.hint and header and header_group == "@org.agenda.header" and header.content:match("^Press ") then
        header.hl_group = rules.hint
    end

    -- The same native line may be compiled again after a date/style change.
    local ok, result = pcall(follow, line)
    line.hl_group = line_group

    if header then
        header.hl_group = header_group
    end

    if not ok then
        error(result, 0)
    end

    local function highlight(token, first, last, group)
        result.highlights[#result.highlights + 1] = {
            hlgroup = group,
            range = Range:new({
                start_line = token.range.start_line,
                end_line = token.range.end_line,
                start_col = token.range.start_col + first - 1,
                end_col = token.range.start_col + last,
            }),
            priority = 4097,
        }
    end

    for _, token in ipairs(line.tokens) do
        if rules.now and token.content == config.org_agenda_current_time_string then
            highlight(token, 1, #token.content, rules.now)
        elseif rules.filter and token.hl_group == "@org.agenda.header" then
            local _, last = token.content:find("Headlines with TAGS match: ", 1, true)

            if last and last < #token.content then
                highlight(token, last + 1, #token.content, rules.filter)
            end
        end
    end

    return result
end

function M.setup(config)
    options = config and vim.tbl_extend("force", require("orgsidian.visual.options").agenda, config) or nil

    if not options and not wrapper then
        return
    end

    local Line = require("orgmode.agenda.view.line")

    if not options then
        if Line.compile == wrapper then
            Line.compile = original
            wrapper = nil
        end

        return
    end

    if Line.compile ~= wrapper then
        local follow = Line.compile
        local adapted

        adapted = function(line)
            -- An external wrapper may retain an older adapter. Only the newest
            -- adapter adds visual ranges; older ones delegate to their base.
            if wrapper ~= adapted then
                return follow(line)
            end

            return compile(line, follow)
        end

        original = follow
        wrapper = adapted
        Line.compile = adapted
    end
end

return M
