local M = {}

local open_to_close = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local close_to_open = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
local motion_history = {}
local x_input_nowait = {}
local feed_key
local supported_filetypes = { "clojure", "clojurescript", "clojurec", "edn", "fennel", "scheme", "racket" }

local function supports_filetype(filetype)
  for _, supported_filetype in ipairs(supported_filetypes) do
    if filetype == supported_filetype then
      return true
    end
  end
  return false
end

local function is_space(char)
  return char == " " or char == "\t" or char == "\r" or char == "\n" or char == ","
end

local function parse(text)
  local length = #text

  local function skip_trivia(index)
    while index <= length do
      local char = text:sub(index, index)
      if is_space(char) then
        index = index + 1
      elseif char == ";" then
        local newline = text:find("\n", index, true)
        index = newline and newline + 1 or length + 1
      else
        break
      end
    end
    return index
  end

  local parse_form
  parse_form = function(index, parent)
    index = skip_trivia(index)
    if index > length then
      return nil, index
    end

    local start = index
    local char = text:sub(index, index)

    if char == "'" or char == "`" or char == "~" or char == "@" then
      index = index + 1
      if char == "~" and text:sub(index, index) == "@" then
        index = index + 1
      end
      local child
      child, index = parse_form(index, nil)
      if not child then
        return nil, index
      end
      local wrapper = { kind = "prefix", start = start, finish = child.finish, children = { child }, parent = parent }
      child.parent = wrapper
      return wrapper, index
    end

    if char == "^" then
      local metadata
      metadata, index = parse_form(index + 1, nil)
      local child
      if metadata then
        child, index = parse_form(index, nil)
      end
      if not metadata or not child then
        return nil, index
      end
      local wrapper = {
        kind = "prefix",
        start = start,
        finish = child.finish,
        children = { metadata, child },
        parent = parent,
      }
      metadata.parent, child.parent = wrapper, wrapper
      return wrapper, index
    end

    if text:sub(index, index + 1) == "#_" or text:sub(index, index + 1) == "#'" then
      local child
      child, index = parse_form(index + 2, nil)
      if not child then
        return nil, index
      end
      local wrapper = { kind = "prefix", start = start, finish = child.finish, children = { child }, parent = parent }
      child.parent = wrapper
      return wrapper, index
    end

    if text:sub(index, index + 1) == "#?" then
      index = index + 2
      if text:sub(index, index) == "@" then
        index = index + 1
      end
      local child
      child, index = parse_form(index, nil)
      if not child then
        return nil, index
      end
      local wrapper = { kind = "prefix", start = start, finish = child.finish, children = { child }, parent = parent }
      child.parent = wrapper
      return wrapper, index
    end

    if char == "#" and text:sub(index + 1, index + 1) == '"' then
      index = index + 1
      char = '"'
    end

    if char == "#" and text:sub(index + 1, index + 1) ~= "{" and text:sub(index + 1, index + 1) ~= ":" then
      local tag_end = index + 1
      while tag_end <= length do
        local tag_char = text:sub(tag_end, tag_end)
        if is_space(tag_char) or open_to_close[tag_char] or close_to_open[tag_char] or tag_char == '"' then
          break
        end
        tag_end = tag_end + 1
      end
      if tag_end > index + 1 then
        local child, next_index = parse_form(tag_end, nil)
        if child then
          local wrapper = { kind = "prefix", start = start, finish = child.finish, children = { child }, parent = parent }
          child.parent = wrapper
          return wrapper, next_index
        end
      end
    end

    if char == '"' then
      index = index + 1
      while index <= length do
        local current = text:sub(index, index)
        if current == "\\" then
          index = index + 2
        elseif current == '"' then
          index = index + 1
          break
        else
          index = index + 1
        end
      end
      return { kind = "string", start = start, finish = math.min(index - 1, length), parent = parent }, index
    end

    if char == "\\" then
      index = index + 1
      while index <= length and not is_space(text:sub(index, index)) do
        index = index + 1
      end
      return { kind = "atom", start = start, finish = index - 1, parent = parent }, index
    end

    local collection_open = char
    if char == "#" and text:sub(index + 1, index + 1) == "{" then
      collection_open = "{"
      index = index + 1
    elseif text:sub(index, index + 1) == "#:" then
      local map_open = text:find("{", index + 2, true)
      if map_open then
        collection_open = "{"
        index = map_open
      end
    end

    if open_to_close[collection_open] then
      local open = index
      local close_char = open_to_close[collection_open]
      local node = {
        kind = "collection",
        start = start,
        open = open,
        children = {},
        parent = parent,
      }
      index = open + 1
      while index <= length do
        index = skip_trivia(index)
        if index > length then
          break
        end
        local current = text:sub(index, index)
        if current == close_char then
          node.close = index
          node.finish = index
          return node, index + 1
        end
        if close_to_open[current] then
          index = index + 1
        else
          local child, next_index = parse_form(index, node)
          if not child or next_index <= index then
            index = index + 1
          else
            node.children[#node.children + 1] = child
            index = next_index
          end
        end
      end
      node.finish = length
      return node, length + 1
    end

    if close_to_open[char] then
      return nil, index
    end

    while index <= length do
      char = text:sub(index, index)
      if is_space(char) or char == ";" or open_to_close[char] or close_to_open[char] then
        break
      end
      index = index + 1
    end
    if index == start then
      index = index + 1
    end
    return { kind = "atom", start = start, finish = index - 1, parent = parent }, index
  end

  local roots = {}
  local index = 1
  while index <= length do
    local node, next_index = parse_form(index, nil)
    if not node or next_index <= index then
      index = index + 1
    else
      roots[#roots + 1] = node
      index = next_index
    end
  end
  return roots
end

local function offset_from_cursor(buf, text)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local offset = cursor[2] + 1
  for row = 1, cursor[1] - 1 do
    offset = offset + #vim.api.nvim_buf_get_lines(buf, row - 1, row, true)[1] + 1
  end
  return math.min(offset, #text + 1)
end

local function cursor_from_offset(text, offset)
  local before = text:sub(1, math.max(offset - 1, 0))
  local lines = vim.split(before, "\n", { plain = true })
  return { #lines, #(lines[#lines] or "") }
end

local function find_node(roots, offset, predicate)
  local best
  local function visit(node)
    if node.start <= offset and offset <= (node.finish or node.start) then
      if not predicate or predicate(node) then
        if not best or node.finish - node.start < best.finish - best.start then
          best = node
        end
      end
      for _, child in ipairs(node.children or {}) do
        visit(child)
      end
    end
  end
  for _, root in ipairs(roots) do
    visit(root)
  end
  return best
end

local function collection_at(roots, offset)
  local best
  local function visit(node)
    if node.kind == "collection" and node.close
      and (offset == node.open or offset == node.close + 1)
      and (not best or node.finish - node.start < best.finish - best.start)
    then
      best = node
    end
    for _, child in ipairs(node.children or {}) do
      visit(child)
    end
  end
  for _, root in ipairs(roots) do
    visit(root)
  end
  return best
end

local function containing_collection(roots, offset)
  return find_node(roots, offset, function(candidate)
    return candidate.kind == "collection"
      and candidate.close ~= nil
      and candidate.open < offset
      and offset <= candidate.close
  end)
end

local function direct_child(parent, node)
  while node and node.parent ~= parent do
    node = node.parent
  end
  return node
end

local function enclosing_collection(node)
  local parent = node and node.parent
  while parent and parent.kind ~= "collection" do
    parent = parent.parent
  end
  return parent
end

local function indent_target(text, roots, offset, indent_width)
  local containing
  local in_string = false
  local function visit(node)
    if node.kind == "string" and node.start <= offset and offset <= node.finish then
      in_string = true
    end
    if node.kind == "collection" and node.close and node.open < offset and offset <= node.close
      and (not containing or node.finish - node.start < containing.finish - containing.start)
    then
      containing = node
    end
    for _, child in ipairs(node.children or {}) do
      visit(child)
    end
  end
  for _, root in ipairs(roots) do
    visit(root)
  end
  if in_string then
    return nil
  end
  if not containing then
    return 0
  end
  local position = cursor_from_offset(text, containing.start)
  if text:sub(offset, offset) == text:sub(containing.close, containing.close) then
    return position[2]
  end
  local opener = text:sub(containing.open, containing.open)
  local anchor = containing.children[opener == "(" and 2 or 1]
  if anchor then
    local anchor_position = cursor_from_offset(text, anchor.start)
    local open_position = cursor_from_offset(text, containing.open)
    if anchor_position[1] == open_position[1] then
      return anchor_position[2]
    end
  end
  return position[2] + indent_width
end

local function fallback_reindent(buf, first_line, last_line)
  local indent_width = vim.bo[buf].shiftwidth == 0 and vim.bo[buf].tabstop or vim.bo[buf].shiftwidth
  for row = math.max(first_line, 1), math.min(last_line, vim.api.nvim_buf_line_count(buf)) do
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, true)
    local text = table.concat(lines, "\n")
    local roots = parse(text)
    local line = lines[row]
    local leading = line:match("^[ \t]*") or ""
    local first_char = line:sub(#leading + 1, #leading + 1)
    if first_char ~= "" then
      local offset = #leading + 1
      for previous = 1, row - 1 do
        offset = offset + #lines[previous] + 1
      end
      local target = indent_target(text, roots, offset, indent_width)
      if target and target ~= #leading then
        vim.api.nvim_buf_set_text(buf, row - 1, 0, row - 1, #leading, { string.rep(" ", target) })
      end
    end
  end
end

local function replace_buffer(buf, text, cursor_offset, reindent_start, reindent_finish)
  local lines = vim.split(text, "\n", { plain = true })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local cursor
  if reindent_start and reindent_finish then
    local namespace = vim.api.nvim_create_namespace("lispy_reindent")
    local mark = cursor_from_offset(text, cursor_offset)
    local mark_id = vim.api.nvim_buf_set_extmark(buf, namespace, mark[1] - 1, mark[2], {
      right_gravity = false,
    })
    local first = cursor_from_offset(text, reindent_start)
    local last = cursor_from_offset(text, reindent_finish)
    if vim.bo[buf].indentexpr ~= "" then
      vim.api.nvim_buf_call(buf, function()
        vim.api.nvim_win_set_cursor(0, { first[1], 0 })
        vim.cmd("normal! " .. math.max(1, last[1] - first[1] + 1) .. "==")
        vim.cmd("normal! 0")
      end)
    else
      fallback_reindent(buf, first[1], last[1])
    end
    local updated = vim.api.nvim_buf_get_extmark_by_id(buf, namespace, mark_id, {})
    if #updated > 0 then
      cursor = { updated[1] + 1, updated[2] }
    end
    vim.api.nvim_buf_del_extmark(buf, namespace, mark_id)
  end
  cursor = cursor or cursor_from_offset(text, cursor_offset)
  vim.api.nvim_win_set_cursor(0, { math.min(cursor[1], #lines), cursor[2] })
end

local function current_context()
  local buf = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, true)
  local text = table.concat(lines, "\n")
  local roots = parse(text)
  local offset = offset_from_cursor(buf, text)
  return buf, text, roots, offset
end

local function transform_collection(action)
  local buf, text, roots, offset = current_context()
  local node = collection_at(roots, offset)
  if not node then
    return false
  end
  return action(buf, text, node, roots, offset)
end

local function move_cursor(text, offset)
  vim.api.nvim_win_set_cursor(0, cursor_from_offset(text, offset))
end

local function list_context(roots, offset)
  return containing_collection(roots, offset) or collection_at(roots, offset)
end

local function collection_at_delimiter_side(roots, offset, opening)
  local best
  local function visit(node)
    if node.kind == "collection" and node.close then
      local matches = opening and node.open == offset or not opening and node.close + 1 == offset
      if matches and (not best or node.finish - node.start < best.finish - best.start) then
        best = node
      end
    end
    for _, child in ipairs(node.children or {}) do
      visit(child)
    end
  end
  for _, root in ipairs(roots) do
    visit(root)
  end
  return best
end

local function delimiter_boundary(text, offset)
  return open_to_close[text:sub(offset, offset)] ~= nil
    or close_to_open[text:sub(offset - 1, offset - 1)] ~= nil
end

local function horizontal_motion(direction)
  return function(_, text, roots, offset)
    local list
    if direction > 0 then
      list = collection_at_delimiter_side(roots, offset, true)
      if list then
        return list.close + 1
      end
      list = collection_at_delimiter_side(roots, offset, false)
      if list then
        local parent = enclosing_collection(list)
        return parent and parent.close + 1 or offset
      end
    else
      list = collection_at_delimiter_side(roots, offset, false)
      if list then
        return list.open
      end
      list = collection_at_delimiter_side(roots, offset, true)
      if list then
        local parent = enclosing_collection(list)
        return parent and parent.open or offset
      end
    end
    return delimiter_boundary(text, offset) and offset or nil
  end
end

local function different_motion(_, text, roots, offset)
  local list = collection_at_delimiter_side(roots, offset, false)
  if list then
    return list.open
  end
  list = collection_at_delimiter_side(roots, offset, true)
  if list then
    return list.close + 1
  end
  return delimiter_boundary(text, offset) and offset or nil
end

local function collect_collections(roots)
  local collections = {}
  local function visit(node)
    if node.kind == "collection" and node.close then
      collections[#collections + 1] = node
    end
    for _, child in ipairs(node.children or {}) do
      visit(child)
    end
  end
  for _, root in ipairs(roots) do
    visit(root)
  end
  table.sort(collections, function(left, right)
    return left.open < right.open
  end)
  return collections
end

local function flow_motion(_, _, roots, offset)
  local node = collection_at(roots, offset)
  if not node then
    return nil
  end
  local collections = collect_collections(roots)
  if offset == node.open then
    for _, candidate in ipairs(collections) do
      if candidate.open > offset then
        return candidate.open
      end
    end
  elseif offset == node.close + 1 then
    for i = #collections, 1, -1 do
      if collections[i].close < offset then
        return collections[i].close
      end
    end
  end
  return offset
end

local function sibling_form_motion(direction)
  return function(_, _, roots, offset)
    local opening = collection_at_delimiter_side(roots, offset, true)
    local closing = collection_at_delimiter_side(roots, offset, false)
    if direction > 0 and opening then
      return opening.close and opening.close + 1 or offset
    elseif direction < 0 and closing then
      return closing.open
    end

    local current = direction > 0 and closing or opening
    local container

    if not current then
      local function find_form_ending_at(nodes)
        local best
        local function visit(node)
          if node.kind ~= "collection" and node.finish + 1 == offset
            and (not best or node.finish - node.start < best.finish - best.start)
          then
            best = node
          end
          for _, child in ipairs(node.children or {}) do
            visit(child)
          end
        end
        for _, node in ipairs(nodes) do
          visit(node)
        end
        return best
      end

      current = find_form_ending_at(roots) or find_node(roots, offset)
      if current and current.kind == "collection"
        and offset ~= current.open and offset ~= current.close
      then
        container = current
        current = nil
      end
    end

    container = (current and current.parent) or container or containing_collection(roots, offset)
    local siblings = container and container.children or roots
    local current_index
    if current then
      for index, sibling in ipairs(siblings) do
        if sibling == current then
          current_index = index
          break
        end
      end
    end

    local target
    if current_index then
      target = siblings[current_index + direction]
    elseif direction > 0 then
      for _, sibling in ipairs(siblings) do
        if sibling.start >= offset then
          target = sibling
          break
        end
      end
    else
      for index = #siblings, 1, -1 do
        if siblings[index].finish < offset then
          target = siblings[index]
          break
        end
      end
    end
    if target then
      if target.kind == "collection" then
        return direction > 0 and target.close and target.close + 1 or target.open
      end
      return target.finish + 1
    end

    local boundary = container or (current and current.kind == "collection" and current)
    if boundary then
      local edge = direction > 0 and boundary.close and boundary.close + 1 or boundary.open
      return edge or offset
    end
    return nil
  end
end

local forward_list_motion = sibling_form_motion(1)
local backward_list_motion = sibling_form_motion(-1)

local function navigation_mapping(key, action, always_mapped)
  return function()
    local moved = false
    local handled = false
    local boundary = false
    for _ = 1, vim.v.count1 do
      local buf, text, roots, offset = current_context()
      boundary = delimiter_boundary(text, offset)
      local target = action(buf, text, roots, offset)
      if not target then
        break
      end
      handled = true
      if target ~= offset then
        local cursor = vim.api.nvim_win_get_cursor(0)
        motion_history[buf] = motion_history[buf] or {}
        motion_history[buf][#motion_history[buf] + 1] = { cursor[1], cursor[2] }
        move_cursor(text, target)
        moved = true
      else
        break
      end
    end
    if not always_mapped and not moved and not handled and not boundary then
      feed_key(key)
    end
  end
end

local function back_motion()
  return function()
    local buf = vim.api.nvim_get_current_buf()
    local history = motion_history[buf]
    local previous = history and table.remove(history)
    if previous then
      local line_count = vim.api.nvim_buf_line_count(buf)
      previous[1] = math.min(previous[1], line_count)
      vim.api.nvim_win_set_cursor(0, previous)
    end
  end
end

local function sibling_context(node, roots)
  local parent = enclosing_collection(node)
  local siblings = roots
  local current = node
  if parent then
    siblings = parent.children
    current = direct_child(parent, node)
  else
    while current.parent do
      current = current.parent
    end
  end
  local index
  for i, child in ipairs(siblings) do
    if child == current then
      index = i
      break
    end
  end
  return siblings, index
end

local function sibling_list_motion(direction)
  return function(_, _, roots, offset)
    local node = collection_at(roots, offset)
    if not node then
      return nil
    end
    local siblings, index = sibling_context(node, roots)
    if not index then
      return offset
    end
    local after_close = offset == node.close + 1
    for sibling_index = index + direction, direction > 0 and #siblings or 1, direction do
      local sibling = siblings[sibling_index]
      if sibling.kind == "collection" and sibling.close then
        return after_close and sibling.close + 1 or sibling.open
      end
    end
    return offset
  end
end

local function slurp_left(buf, text, node, roots)
  local siblings, index = sibling_context(node, roots)
  local previous = index and siblings[index - 1]
  if not previous then
    return false
  end
  local open = text:sub(node.open, node.open)
  local changed = text:sub(1, previous.start - 1)
    .. open
    .. text:sub(previous.start, node.open - 1)
    .. text:sub(node.open + 1)
  replace_buffer(buf, changed, previous.start, previous.start, node.finish)
  return true
end

local function slurp_right(buf, text, node, roots)
  local siblings, index = sibling_context(node, roots)
  local next_form = index and siblings[index + 1]
  if not next_form then
    return false
  end
  local close = text:sub(node.close, node.close)
  local separator = text:sub(node.close + 1, next_form.start - 1)
  if separator:find("\n", 1, true) and separator:match("^%s*$") then
    local node_position = cursor_from_offset(text, node.start)
    local indent_width = vim.bo.shiftwidth == 0 and vim.bo.tabstop or vim.bo.shiftwidth
    local newline_count = select(2, separator:gsub("\n", ""))
    separator = string.rep("\n", newline_count)
      .. string.rep(" ", node_position[2] + indent_width)
  end
  local moved_form = text:sub(next_form.start, next_form.finish)
  local changed = text:sub(1, node.close - 1)
    .. separator
    .. moved_form
    .. close
    .. text:sub(next_form.finish + 1)
  local cursor_offset = node.close + #separator + #moved_form + 1
  replace_buffer(buf, changed, cursor_offset, node.start, cursor_offset)
  return true
end

local function barf_left(buf, text, node)
  if #node.children < 2 then
    return false
  end
  local open = text:sub(node.open, node.open)
  local second = node.children[2]
  local changed = text:sub(1, node.open - 1)
    .. text:sub(node.open + 1, second.start - 1)
    .. open
    .. text:sub(second.start)
  replace_buffer(buf, changed, second.start - 1, node.start, node.finish)
  return true
end

local function barf_right(buf, text, node)
  if #node.children < 2 then
    return false
  end
  local previous = node.children[#node.children - 1]
  local last = node.children[#node.children]
  local separator = text:sub(previous.finish + 1, last.start - 1)
  local trailing = text:sub(last.finish + 1, node.close - 1)
  if separator:find(";", 1, true) or trailing:find(";", 1, true) then
    vim.notify("LispyNvim: cannot barf across a comment", vim.log.levels.WARN)
    return false
  end
  local close = text:sub(node.close, node.close)
  local changed = text:sub(1, previous.finish)
    .. close
    .. separator
    .. text:sub(last.start, last.finish)
    .. trailing
    .. text:sub(node.close + 1)
  replace_buffer(buf, changed, previous.finish + 2, node.start, node.finish)
  return true
end

local function resize_list(key)
  return function(buf, text, node, roots, offset)
    if key == "<" then
      if offset == node.open then
        return slurp_left(buf, text, node, roots)
      end
      return barf_right(buf, text, node)
    end
    if offset == node.open then
      return barf_left(buf, text, node)
    end
    return slurp_right(buf, text, node, roots)
  end
end

local function raise(buf, text, node)
  local parent = enclosing_collection(node)
  local child = parent and direct_child(parent, node)
  if not child then
    return false
  end
  local changed = text:sub(1, parent.start - 1)
    .. text:sub(child.start, child.finish)
    .. text:sub(parent.finish + 1)
  replace_buffer(buf, changed, parent.start)
  return true
end

local function splice(buf, text, node)
  local start = node.start
  local body_start = node.open + 1
  local changed = text:sub(1, start - 1)
    .. text:sub(body_start, node.close - 1)
    .. text:sub(node.close + 1)
  replace_buffer(buf, changed, start)
  return true
end

local function delete_form(buf, text, node)
  local changed = text:sub(1, node.start - 1) .. text:sub(node.finish + 1)
  replace_buffer(buf, changed, node.start)
  return true
end

local function move_form(direction)
  return function(buf, text, node, roots)
    local siblings, index = sibling_context(node, roots)
    local target_index = index and index + direction
    local other = target_index and siblings[target_index]
    if not index or not other then
      return false
    end
    local current = siblings[index]
    local left, right = direction > 0 and current or other, direction > 0 and other or current
    local separator = text:sub(left.finish + 1, right.start - 1)
    if separator:find(";", 1, true) then
      vim.notify("LispyNvim: cannot move a form across a comment", vim.log.levels.WARN)
      return false
    end
    local left_text = text:sub(left.start, left.finish)
    local right_text = text:sub(right.start, right.finish)
    local changed = text:sub(1, left.start - 1)
      .. right_text
      .. separator
      .. left_text
      .. text:sub(right.finish + 1)
    local new_start = direction > 0 and left.start + #right_text + #separator or left.start
    replace_buffer(buf, changed, new_start)
    return true
  end
end

local function convolute(buf, text, node)
  local outer = enclosing_collection(node)
  if not outer or #outer.children < 2 or outer.children[#outer.children] ~= direct_child(outer, node) then
    return false
  end
  local outer_head = outer.children[1]
  local inner_head = node.children[1]
  if not inner_head or outer_head.kind ~= "atom" or inner_head.kind ~= "atom" then
    return false
  end
  local outer_args = {}
  for i = 2, #outer.children - 1 do
    local child = outer.children[i]
    outer_args[#outer_args + 1] = text:sub(child.start, child.finish)
  end
  for i = 2, #node.children do
    local child = node.children[i]
    outer_args[#outer_args + 1] = text:sub(child.start, child.finish)
  end
  local inner_name = text:sub(inner_head.start, inner_head.finish)
  local outer_name = text:sub(outer_head.start, outer_head.finish)
  local changed_form = "(" .. inner_name .. " (" .. outer_name
    .. (#outer_args > 0 and " " .. table.concat(outer_args, " ") or "")
    .. "))"
  local changed = text:sub(1, outer.start - 1) .. changed_form .. text:sub(outer.finish + 1)
  replace_buffer(buf, changed, outer.start)
  return true
end

local function stringify(buf, text, node)
  local form = text:sub(node.start, node.finish)
  local quoted = '"' .. form:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n") .. '"'
  local changed = text:sub(1, node.start - 1) .. quoted .. text:sub(node.finish + 1)
  replace_buffer(buf, changed, node.start)
  return true
end

local function replace_form(buf, text, node, replacement)
  local changed = text:sub(1, node.start - 1) .. replacement .. text:sub(node.finish + 1)
  replace_buffer(buf, changed, node.start)
  return true
end

local function form_source(text, node)
  return text:sub(node.start, node.finish)
end

local function form_head(text, node)
  local head = node and node.children and node.children[1]
  return head and text:sub(head.start, head.finish) or nil
end

local function cond_to_if(buf, text, node)
  if form_head(text, node) ~= "cond" then
    return false
  end
  local clauses = {}
  for i = 2, #node.children, 2 do
    if not node.children[i + 1] then
      return false
    end
    clauses[#clauses + 1] = {
      test = form_source(text, node.children[i]),
      body = form_source(text, node.children[i + 1]),
    }
  end
  if #clauses == 0 then
    return false
  end
  local result = "nil"
  local last = clauses[#clauses]
  if last.test == ":else" then
    result = last.body
    clauses[#clauses] = nil
  end
  for i = #clauses, 1, -1 do
    local clause = clauses[i]
    result = "(if " .. clause.test .. " " .. clause.body .. " " .. result .. ")"
  end
  return replace_form(buf, text, node, result)
end

local function if_to_cond(buf, text, node)
  if form_head(text, node) ~= "if" or #node.children ~= 4 then
    return false
  end
  local clauses = {}
  local current = node
  while form_head(text, current) == "if" and #current.children == 4 do
    clauses[#clauses + 1] = form_source(text, current.children[2])
    clauses[#clauses + 1] = form_source(text, current.children[3])
    current = current.children[4]
  end
  clauses[#clauses + 1] = ":else"
  clauses[#clauses + 1] = form_source(text, current)
  return replace_form(buf, text, node, "(cond " .. table.concat(clauses, " ") .. ")")
end

local function toggle_thread_last(buf, text, node)
  if form_head(text, node) == "->>" and #node.children >= 2 then
    local result = form_source(text, node.children[2])
    for i = 3, #node.children do
      local step = node.children[i]
      if step.kind == "collection" and #step.children > 0 then
        local parts = {}
        for j = 1, #step.children do
          parts[#parts + 1] = form_source(text, step.children[j])
        end
        parts[#parts + 1] = result
        result = "(" .. table.concat(parts, " ") .. ")"
      else
        result = "(" .. form_source(text, step) .. " " .. result .. ")"
      end
    end
    return replace_form(buf, text, node, result)
  end

  local steps = {}
  local function decompose(form)
    if form.kind ~= "collection" or #form.children < 2 then
      return form, steps
    end
    local last = form.children[#form.children]
    local base = last
    if last.kind == "collection" then
      base = decompose(last)
    end
    local step = {}
    for i = 1, #form.children - 1 do
      step[#step + 1] = form_source(text, form.children[i])
    end
    steps[#steps + 1] = "(" .. table.concat(step, " ") .. ")"
    return base, steps
  end
  local base = decompose(node)
  if #steps < 2 then
    return false
  end
  local result = "(->> " .. form_source(text, base) .. " " .. table.concat(steps, " ") .. ")"
  return replace_form(buf, text, node, result)
end

local function defn_to_fn(buf, text, node)
  local head = form_head(text, node)
  if head ~= "defn" and head ~= "defn-" then
    return false
  end
  local name, params = node.children[2], node.children[3]
  if not name or not params or params.kind ~= "collection" or text:sub(params.open, params.open) ~= "[" then
    vim.notify("LispyNvim: defn conversion supports only a name followed by a parameter vector", vim.log.levels.WARN)
    return false
  end
  local body = {}
  for i = 4, #node.children do
    body[#body + 1] = form_source(text, node.children[i])
  end
  if #body == 0 then
    return false
  end
  return replace_form(buf, text, node, "(fn " .. form_source(text, params) .. " " .. table.concat(body, " ") .. ")")
end

local function fn_to_defn(buf, text, node)
  if form_head(text, node) ~= "fn" and form_head(text, node) ~= "fn*" then
    return false
  end
  local params_index = node.children[2] and node.children[2].kind == "collection"
      and text:sub(node.children[2].open, node.children[2].open) == "[" and 2 or 3
  local params = node.children[params_index]
  if not params or params.kind ~= "collection" or text:sub(params.open, params.open) ~= "[" then
    return false
  end
  local body = {}
  for i = params_index + 1, #node.children do
    body[#body + 1] = form_source(text, node.children[i])
  end
  if #body == 0 then
    return false
  end
  local buf_number = buf
  local changedtick = vim.api.nvim_buf_get_changedtick(buf)
  vim.ui.input({ prompt = "defn name: " }, function(name)
    if not name or name == "" then
      return
    end
    if not vim.api.nvim_buf_is_valid(buf_number)
      or vim.api.nvim_buf_get_changedtick(buf_number) ~= changedtick
    then
      vim.notify("LispyNvim: source form changed before naming completed", vim.log.levels.WARN)
      return
    end
    local replacement = "(defn " .. name .. " " .. form_source(text, params) .. " " .. table.concat(body, " ") .. ")"
    replace_form(buf_number, text, node, replacement)
  end)
  return true
end

local function flatten_inline_call(buf, text, call)
  local fn = call.children[1]
  if not fn or fn.kind ~= "collection" or form_head(text, fn) ~= "fn" then
    return false
  end
  local params_index = fn.children[2] and fn.children[2].kind == "collection"
      and text:sub(fn.children[2].open, fn.children[2].open) == "[" and 2 or 3
  local params = fn.children[params_index]
  if not params or params.kind ~= "collection" or #call.children - 1 ~= #params.children then
    return false
  end
  local bindings = {}
  for i, param in ipairs(params.children) do
    if param.kind ~= "atom" then
      return false
    end
    bindings[text:sub(param.start, param.finish)] = form_source(text, call.children[i + 1])
  end
  local body = {}
  for i = params_index + 1, #fn.children do
    body[#body + 1] = fn.children[i]
  end
  if #body == 0 then
    return false
  end
  local replacements = {}
  local function visit(node, quoted)
    if node.kind == "prefix" then
      local prefix = text:sub(node.start, node.children[1] and node.children[1].start - 1 or node.start)
      if prefix:find("'", 1, true) or prefix:find("`", 1, true) then
        quoted = true
      end
    end
    if not quoted and node.kind == "atom" then
      local value = bindings[text:sub(node.start, node.finish)]
      if value then
        replacements[#replacements + 1] = { start = node.start, finish = node.finish, value = value }
      end
    end
    for _, child in ipairs(node.children or {}) do
      visit(child, quoted)
    end
  end
  for _, form in ipairs(body) do
    visit(form, false)
  end
  local body_start = body[1].start
  local body_text = text:sub(body_start, body[#body].finish)
  table.sort(replacements, function(left, right)
    return left.start > right.start
  end)
  for _, replacement in ipairs(replacements) do
    local replace_start = replacement.start - body_start + 1
    local replace_end = replacement.finish - body_start + 1
    body_text = body_text:sub(1, replace_start - 1) .. replacement.value .. body_text:sub(replace_end + 1)
  end
  local result = #body == 1 and body_text or "(do " .. body_text .. ")"
  return replace_form(buf, text, call, result)
end

local function has_line_comment(text, start, finish)
  local in_string, escaped = false, false
  for i = start, finish do
    local char = text:sub(i, i)
    if in_string then
      if escaped then
        escaped = false
      elseif char == "\\" then
        escaped = true
      elseif char == '"' then
        in_string = false
      end
    elseif char == '"' then
      in_string = true
    elseif char == ";" then
      return true
    end
  end
  return false
end

local function formatted_form(text, node)
  if node.kind ~= "collection" then
    return form_source(text, node)
  end
  local prefix = text:sub(node.start, node.open)
  local close = text:sub(node.close, node.close)
  if #node.children == 0 then
    return prefix .. close
  end
  local children = {}
  for _, child in ipairs(node.children) do
    children[#children + 1] = formatted_form(text, child)
  end
  return prefix .. table.concat(children, " ") .. close
end

local function format_collection()
  return function(buf, text, node)
    if has_line_comment(text, node.start, node.finish) then
      vim.notify("LispyNvim: formatting a form containing line comments is unsupported", vim.log.levels.WARN)
      return false
    end
    return replace_form(buf, text, node, formatted_form(text, node))
  end
end

local function split_collection(buf, text, node, _, offset)
  local split_index
  for i, child in ipairs(node.children) do
    if child.start <= offset and offset <= child.finish then
      split_index = i
      break
    elseif child.start > offset then
      split_index = i
      break
    end
  end
  if not split_index or split_index <= 1 or split_index > #node.children then
    return false
  end
  local left, right = {}, {}
  for i = 1, #node.children do
    local target = i < split_index and left or right
    target[#target + 1] = form_source(text, node.children[i])
  end
  local open = text:sub(node.open, node.open)
  local close = text:sub(node.close, node.close)
  local replacement = open .. table.concat(left, " ") .. close .. " "
    .. open .. table.concat(right, " ") .. close
  return replace_form(buf, text, node, replacement)
end

local function join_collection(buf, text, node, roots)
  local siblings, index = sibling_context(node, roots)
  local next_form = index and siblings[index + 1]
  if node.kind ~= "collection" or not next_form or next_form.kind ~= "collection"
    or text:sub(node.open, node.open) ~= text:sub(next_form.open, next_form.open)
  then
    return false
  end
  if has_line_comment(text, node.start, next_form.finish) then
    vim.notify("LispyNvim: cannot join forms containing line comments", vim.log.levels.WARN)
    return false
  end
  local children = {}
  for _, child in ipairs(node.children) do
    children[#children + 1] = form_source(text, child)
  end
  for _, child in ipairs(next_form.children) do
    children[#children + 1] = form_source(text, child)
  end
  local replacement = text:sub(node.open, node.open) .. table.concat(children, " ")
    .. text:sub(node.close, node.close)
  local changed = text:sub(1, node.start - 1) .. replacement .. text:sub(next_form.finish + 1)
  replace_buffer(buf, changed, node.start)
  return true
end

local function comment_form(buf, text, node)
  local parent = node.parent
  while parent and parent.kind == "prefix" do
    if text:sub(parent.start, parent.start + 1) == "#_" then
      local uncommented = text:sub(node.start, node.finish)
      local changed = text:sub(1, parent.start - 1) .. uncommented .. text:sub(parent.finish + 1)
      replace_buffer(buf, changed, parent.start)
      return true
    end
    parent = parent.parent
  end
  local form = form_source(text, node)
  return replace_form(buf, text, node, "#_" .. form)
end

local function insert_pair(key, open, close, always)
  return function()
    local buf, text, roots, offset = current_context()
    if not always and not collection_at(roots, offset) then
      if not delimiter_boundary(text, offset) then
        feed_key(key)
      end
      return
    end
    local cursor = vim.api.nvim_win_get_cursor(0)
    vim.api.nvim_buf_set_text(buf, cursor[1] - 1, cursor[2], cursor[1] - 1, cursor[2], { open .. close })
    vim.api.nvim_win_set_cursor(0, { cursor[1], cursor[2] + 1 })
  end
end

local function insert_quote()
  local pair = insert_pair('"', '"', '"', true)
  return function()
    local _, text, roots, offset = current_context()
    local string_node = find_node(roots, offset, function(node)
      return node.kind == "string" and node.start < offset and offset <= node.finish
    end)
    if not string_node then
      pair()
    elseif offset == string_node.finish and text:sub(offset, offset) == '"' then
      move_cursor(text, offset + 1)
    else
      feed_key('"')
    end
  end
end

local function root_form(node)
  while node and node.parent do
    node = node.parent
  end
  return node
end

local function top_level_collection(node)
  while node and node.kind == "prefix" do
    node = node.children[#node.children]
  end
  return node and node.kind == "collection" and node or nil
end

local function nodes_of_kind(node, kind, output)
  if node.kind == kind then
    output[#output + 1] = node
  end
  for _, child in ipairs(node.children or {}) do
    nodes_of_kind(child, kind, output)
  end
end

local function flash_select(text, candidates, on_select, wrap)
  if #candidates == 0 then
    return
  end
  local ok, flash = pcall(require, "flash")
  if not ok or type(flash.jump) ~= "function" then
    vim.notify("LispyNvim: install folke/flash.nvim for ace navigation", vim.log.levels.ERROR)
    return
  end

  local buf = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local changedtick = vim.api.nvim_buf_get_changedtick(buf)
  local choices = {}
  for _, candidate in ipairs(candidates) do
    local start_pos = cursor_from_offset(text, candidate.start)
    choices[start_pos[1] .. ":" .. start_pos[2]] = candidate
  end

  flash.jump({
    pattern = ".",
    search = {
      mode = function(pattern)
        -- Keep Flash's labels from being filtered out by the wildcard search.
        return pattern, "\\%$"
      end,
      multi_window = false,
      wrap = wrap == true,
    },
    jump = { pos = "range", autojump = false },
    label = { after = true, before = false, current = true, min_pattern_length = 0 },
    matcher = function(target_win)
      if target_win ~= win or not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_win_get_buf(win) ~= buf then
        return {}
      end
      local matches = {}
      for _, candidate in ipairs(candidates) do
        matches[#matches + 1] = {
          win = win,
          pos = cursor_from_offset(text, candidate.start),
          end_pos = cursor_from_offset(text, candidate.finish),
        }
      end
      return matches
    end,
    action = function(match, state)
      state:hide()
      if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf)
        or vim.api.nvim_get_current_win() ~= win or vim.api.nvim_win_get_buf(win) ~= buf
      then
        vim.notify("LispyNvim: source buffer changed during Flash selection", vim.log.levels.WARN)
        return
      end
      if vim.api.nvim_buf_get_changedtick(buf) ~= changedtick then
        vim.notify("LispyNvim: source form changed during Flash selection", vim.log.levels.WARN)
        return
      end
      local candidate = choices[match.pos[1] .. ":" .. match.pos[2]]
      if not candidate then
        vim.notify("LispyNvim: Flash returned an unknown ace target", vim.log.levels.ERROR)
        return
      end
      on_select(buf, text, candidate)
    end,
  })
end

local function ace_symbol()
  local _, text, roots, offset = current_context()
  local current = find_node(roots, offset, function(node)
    return node.kind == "atom"
  end)
  local at_list = collection_at(roots, offset) or containing_collection(roots, offset)
  local root = root_form(current or at_list)
  if not root then
    return
  end
  local nodes = {}
  nodes_of_kind(root, "atom", nodes)
  local candidates = {}
  for _, node in ipairs(nodes) do
    candidates[#candidates + 1] = { start = node.start, finish = node.finish, node = node }
  end
  flash_select(text, candidates, function(_, source_text, choice)
    move_cursor(source_text, choice.finish + 1)
  end)
end

local function ace_paren()
  local _, text, roots, offset = current_context()
  local root = root_form(containing_collection(roots, offset) or collection_at(roots, offset))
  if not root then
    return
  end
  local nodes, candidates = {}, {}
  nodes_of_kind(root, "collection", nodes)
  for _, node in ipairs(nodes) do
    candidates[#candidates + 1] = { start = node.open, finish = node.open, node = node }
  end
  flash_select(text, candidates, function(_, source_text, choice)
    move_cursor(source_text, choice.node.open)
  end)
end

local function top_form_navigation()
  local _, text, roots, offset = current_context()
  local current = collection_at(roots, offset)
  if not current then
    return
  end

  local top = top_level_collection(root_form(current))
  if not top then
    return
  end
  if offset ~= top.open then
    move_cursor(text, top.open)
    return
  end

  local first_line, last_line = vim.fn.line("w0"), vim.fn.line("w$")
  local candidates = {}
  for _, root in ipairs(roots) do
    local node = top_level_collection(root)
    if node then
      local row = cursor_from_offset(text, node.open)[1]
      if row >= first_line and row <= last_line then
        candidates[#candidates + 1] = { start = node.open, finish = node.open, node = node }
      end
    end
  end
  flash_select(text, candidates, function(_, source_text, choice)
    move_cursor(source_text, choice.start)
  end, true)
end

local function ace_char()
  local _, text, roots, offset = current_context()
  local root = root_form(containing_collection(roots, offset) or collection_at(roots, offset))
  if not root then
    return
  end
  local candidates = {}
  for position = root.start, root.finish do
    local char = text:sub(position, position)
    if not is_space(char) and char ~= ";" and char ~= '"' then
      candidates[#candidates + 1] = { start = position, finish = position }
    end
  end
  flash_select(text, candidates, function(_, source_text, choice)
    move_cursor(source_text, choice.start)
  end)
end

local function form_at(roots, offset)
  return collection_at(roots, offset)
    or find_node(roots, offset, function(candidate)
      return candidate.kind == "collection" and candidate.close ~= nil
    end)
    or find_node(roots, offset)
end

local function set_form_register(source)
  vim.fn.setreg('"', source)
  if vim.o.clipboard:find("unnamedplus", 1, true) then
    vim.fn.setreg("+", source)
  elseif vim.o.clipboard:find("unnamed", 1, true) then
    vim.fn.setreg("*", source)
  end
end

local function copy_form()
  local _, text, roots, offset = current_context()
  local node = form_at(roots, offset)
  if node then
    set_form_register(form_source(text, node))
  end
end

local function cut_form(buf, text, node)
  set_form_register(form_source(text, node))
  return delete_form(buf, text, node)
end

local function paste_form()
  local buf, text, roots, offset = current_context()
  local node = form_at(roots, offset)
  if not node then
    return
  end
  local replacement = vim.fn.getreg('"')
  local changed = text:sub(1, node.start - 1) .. replacement .. text:sub(node.finish + 1)
  replace_buffer(buf, changed, node.start)
end

local function eval_form()
  local buf, text, roots, offset = current_context()
  local node = form_at(roots, offset)
  if not node then
    vim.notify("LispyNvim: no form at the cursor", vim.log.levels.WARN)
    return
  end
  if vim.fn.exists(":ConjureEval") == 0 then
    vim.notify("LispyNvim: install Conjure to evaluate Clojure forms", vim.log.levels.ERROR)
    return
  end

  local start_pos = cursor_from_offset(text, node.start)
  local end_pos = cursor_from_offset(text, node.finish)
  vim.api.nvim_buf_set_mark(buf, "<", start_pos[1], start_pos[2], {})
  vim.api.nvim_buf_set_mark(buf, ">", end_pos[1], end_pos[2], {})
  vim.cmd({ cmd = "ConjureEval", range = { start_pos[1], end_pos[1] } })
end

local function conjure_eval_api()
  local ok, eval = pcall(require, "conjure.eval")
  if not ok then
    vim.notify("LispyNvim: install Conjure to evaluate Clojure forms", vim.log.levels.ERROR)
    return nil
  end
  local eval_str = eval["eval-str"] or eval.eval_str
  if type(eval_str) ~= "function" then
    vim.notify("LispyNvim: this Conjure version does not expose eval-str", vim.log.levels.ERROR)
    return nil
  end
  return eval_str
end

local function submit_repl_eval(code, origin, range, on_result)
  local eval_str = conjure_eval_api()
  if not eval_str then
    return false
  end
  local opts = { code = code, origin = origin }
  if range then
    opts.range = range
  end
  if on_result then
    opts["on-result"] = function(result)
      on_result(result)
    end
  end
  local submitted, err = pcall(eval_str, opts)
  if not submitted then
    vim.notify("LispyNvim: Conjure evaluation failed: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end
  return true
end

local function result_lines_on_next_line(result, indent)
  local lines = vim.split(result, "\n", { plain = true })
  lines[1] = string.rep(" ", indent) .. lines[1]
  table.insert(lines, 1, "")
  return lines
end

local function column_after(text, start_col)
  local last_newline
  for index = 1, #text do
    if text:sub(index, index) == "\n" then
      last_newline = index
    end
  end
  return last_newline and (#text - last_newline) or (start_col + #text)
end

local function format_expanded_form(text, node, column, multiline)
  if node.kind == "prefix" then
    local result = text:sub(node.start, node.children[1].start - 1)
    local current_column = column + #result
    for index, child in ipairs(node.children) do
      if index > 1 then
        local previous = node.children[index - 1]
        local separator = text:sub(previous.finish + 1, child.start - 1)
        if not multiline and separator:find("\n", 1, true) then
          separator = " "
        end
        result = result .. separator
        current_column = column_after(separator, current_column)
      end
      local formatted = format_expanded_form(text, child, current_column, multiline and index == #node.children)
      result = result .. formatted
      current_column = column_after(formatted, current_column)
    end
    return result
  end
  if node.kind ~= "collection" then
    return text:sub(node.start, node.finish)
  end

  local opening = text:sub(node.start, node.open)
  local closing = text:sub(node.close, node.close)
  if #node.children == 0 then
    return opening .. closing
  end

  if multiline and text:sub(node.open, node.open) == "(" and #node.children >= 2 then
    local head = format_expanded_form(text, node.children[1], column + #opening, false)
    local argument_column = column + #opening + #head + 1
    local result = opening .. head .. " "
      .. format_expanded_form(text, node.children[2], argument_column, false)
    for index = 3, #node.children do
      result = result .. "\n" .. string.rep(" ", argument_column)
        .. format_expanded_form(text, node.children[index], argument_column, false)
    end
    return result .. closing
  end

  local result = opening
  local current_column = column + #opening
  for index, child in ipairs(node.children) do
    if index > 1 then
      result = result .. " "
      current_column = current_column + 1
    end
    local formatted = format_expanded_form(text, child, current_column, false)
    result = result .. formatted
    current_column = column_after(formatted, current_column)
  end
  return result .. closing
end

local function format_expansion(result, indent)
  local roots = parse(result)
  if #roots == 1 and (roots[1].kind == "prefix" or (roots[1].kind == "collection" and roots[1].close)) then
    return format_expanded_form(result, roots[1], indent, true)
  end
  return result
end

local function eval_transform(replace)
  local buf, text, roots, offset = current_context()
  local node = form_at(roots, offset)
  if not node then
    vim.notify("LispyNvim: no form at the cursor", vim.log.levels.WARN)
    return
  end
  local start_pos = cursor_from_offset(text, node.start)
  local end_pos = cursor_from_offset(text, node.finish + 1)
  local namespace = vim.api.nvim_create_namespace("lispy_eval")
  local start_mark = vim.api.nvim_buf_set_extmark(buf, namespace, start_pos[1] - 1, start_pos[2], { right_gravity = false })
  local end_mark = vim.api.nvim_buf_set_extmark(buf, namespace, end_pos[1] - 1, end_pos[2], { right_gravity = true })
  local form = text:sub(node.start, node.finish)
  local function on_result(result, eval_error)
    if eval_error or type(result) ~= "string" then
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
        vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
      end
      vim.notify(
        "LispyNvim: evaluation failed: " .. tostring(eval_error or "REPL returned no result"),
        vim.log.levels.ERROR
      )
      return
    end
    if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
      vim.notify("LispyNvim: result arrived after the source buffer was closed", vim.log.levels.WARN)
      return
    end
    local first = vim.api.nvim_buf_get_extmark_by_id(buf, namespace, start_mark, {})
    local last = vim.api.nvim_buf_get_extmark_by_id(buf, namespace, end_mark, {})
    if #first == 0 or #last == 0 then
      vim.notify("LispyNvim: source form changed before evaluation completed", vim.log.levels.WARN)
      return
    end
    if replace then
      vim.api.nvim_buf_set_text(buf, first[1], first[2], last[1], last[2], vim.split(result, "\n", { plain = true }))
    else
      vim.api.nvim_buf_set_text(
        buf,
        last[1],
        last[2],
        last[1],
        last[2],
        result_lines_on_next_line(result, first[2])
      )
    end
    vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
    vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
  end
  local submitted = submit_repl_eval(form, replace and "lispy-eval-replace" or "lispy-eval-insert", {
    start = { start_pos[1], start_pos[2] },
    ["end"] = { end_pos[1], end_pos[2] },
  }, on_result)
  if not submitted then
    vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
    vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
  end
end

local function eval_insert()
  eval_transform(false)
end

local function eval_replace()
  eval_transform(true)
end

local function macroexpand_insert(expand_all)
  local buf, text, roots, offset = current_context()
  local node = form_at(roots, offset)
  if not node then
    vim.notify("LispyNvim: no form at the cursor", vim.log.levels.WARN)
    return
  end
  local start_pos = cursor_from_offset(text, node.start)
  local end_pos = cursor_from_offset(text, node.finish + 1)
  local namespace = vim.api.nvim_create_namespace("lispy_macroexpand")
  local start_mark = vim.api.nvim_buf_set_extmark(buf, namespace, start_pos[1] - 1, start_pos[2], { right_gravity = false })
  local end_mark = vim.api.nvim_buf_set_extmark(buf, namespace, end_pos[1] - 1, end_pos[2], { right_gravity = true })
  local expander = expand_all and "macroexpand" or "macroexpand-1"
  local function on_result(result, eval_error)
    if eval_error then
      vim.notify("LispyNvim: macroexpand failed: " .. tostring(eval_error), vim.log.levels.ERROR)
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
        vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
      end
      return
    end
    if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
      vim.notify("LispyNvim: macroexpand result arrived after the source buffer was closed", vim.log.levels.WARN)
      return
    end
    local first = vim.api.nvim_buf_get_extmark_by_id(buf, namespace, start_mark, {})
    local last = vim.api.nvim_buf_get_extmark_by_id(buf, namespace, end_mark, {})
    if #first == 0 or #last == 0 then
      vim.notify("LispyNvim: source form changed before macroexpand completed", vim.log.levels.WARN)
      return
    end
    if type(result) ~= "string" then
      vim.notify("LispyNvim: REPL returned no macroexpand result", vim.log.levels.ERROR)
      vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
      vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
      return
    end
    vim.api.nvim_buf_set_text(
      buf,
      last[1],
      last[2],
      last[1],
      last[2],
      result_lines_on_next_line(format_expansion(result, first[2]), first[2])
    )
    vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
    vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
  end
  local submitted = submit_repl_eval(
    "(" .. expander .. " '" .. text:sub(node.start, node.finish) .. ")",
    "lispy-macroexpand",
    nil,
    on_result
  )
  if not submitted then
    vim.api.nvim_buf_del_extmark(buf, namespace, start_mark)
    vim.api.nvim_buf_del_extmark(buf, namespace, end_mark)
  end
end

local function macroexpand_mapping(key, expand_all)
  return function()
    local _, text, roots, offset = current_context()
    if not delimiter_boundary(text, offset) then
      feed_key(key)
    elseif form_at(roots, offset) then
      macroexpand_insert(expand_all)
    end
  end
end

local function with_lsp(action, label)
  local buf = vim.api.nvim_get_current_buf()
  if #vim.lsp.get_clients({ bufnr = buf }) == 0 then
    vim.notify("LispyNvim: " .. label .. " requires an attached language server", vim.log.levels.WARN)
    return
  end
  action()
end

local function goto_definition()
  local buf, text, roots, offset = current_context()
  local node = containing_collection(roots, offset) or collection_at(roots, offset)
  if node then
    local symbol = node.children[1]
    if symbol and symbol.kind == "atom" then
      move_cursor(text, symbol.start)
    end
  end
  with_lsp(vim.lsp.buf.definition, "definition lookup")
end

local function goto_workspace_symbol()
  with_lsp(function()
    vim.lsp.buf.workspace_symbol()
  end, "workspace symbol lookup")
end

local function goto_document_symbol()
  with_lsp(vim.lsp.buf.document_symbol, "document symbol lookup")
end

local function describe_symbol()
  with_lsp(vim.lsp.buf.hover, "hover documentation")
end

local function show_signature()
  with_lsp(vim.lsp.buf.signature_help, "signature help")
end

local function jump_back()
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-o>", true, false, true), "n", false)
end

local function definition_at_cursor()
  with_lsp(vim.lsp.buf.definition, "definition lookup")
end

local function create_buffer_commands(buf)
  vim.api.nvim_buf_create_user_command(buf, "LispyEval", eval_form, { desc = "Evaluate the form under the cursor with the active REPL" })
  vim.api.nvim_buf_create_user_command(buf, "LispyToIfs", function()
    transform_collection(cond_to_if)
  end, { desc = "Convert the current cond form to nested if forms" })
  vim.api.nvim_buf_create_user_command(buf, "LispyToCond", function()
    transform_collection(if_to_cond)
  end, { desc = "Convert the current nested if form to cond" })
  vim.api.nvim_buf_create_user_command(buf, "LispyThreadLast", function()
    transform_collection(toggle_thread_last)
  end, { desc = "Toggle an expression to or from thread-last" })
  vim.api.nvim_buf_create_user_command(buf, "LispyFlatten", function()
    transform_collection(flatten_inline_call)
  end, { desc = "Inline a call to an anonymous function" })
  vim.api.nvim_buf_create_user_command(buf, "LispyDefnToFn", function()
    transform_collection(defn_to_fn)
  end, { desc = "Convert a defn form to fn" })
  vim.api.nvim_buf_create_user_command(buf, "LispyFnToDefn", function()
    transform_collection(fn_to_defn)
  end, { desc = "Convert an fn form to a named defn" })
  vim.api.nvim_buf_create_user_command(buf, "LispyEvalInsert", eval_insert, { desc = "Evaluate and insert the result after the form" })
  vim.api.nvim_buf_create_user_command(buf, "LispyEvalReplace", eval_replace, { desc = "Evaluate and replace the form" })
  vim.api.nvim_buf_create_user_command(buf, "LispyDefinition", goto_definition, { desc = "Go to the current Clojure definition through LSP" })
  vim.api.nvim_buf_create_user_command(buf, "LispyWorkspaceSymbol", goto_workspace_symbol, { desc = "Search LSP workspace symbols" })
  vim.api.nvim_buf_create_user_command(buf, "LispyDocumentSymbols", goto_document_symbol, { desc = "List symbols in the current document" })
  vim.api.nvim_buf_create_user_command(buf, "LispyDescribe", describe_symbol, { desc = "Show LSP hover documentation" })
  vim.api.nvim_buf_create_user_command(buf, "LispySignature", show_signature, { desc = "Show LSP signature help" })
end

feed_key = function(key)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "nti", false)
end

local function boundary_input_mapping(key)
  return function()
    local _, text, _, offset = current_context()
    if not delimiter_boundary(text, offset) then
      feed_key(key)
    end
  end
end

local function update_x_input_mapping(buf, map_opts)
  if x_input_nowait[buf] == nil then
    return
  end
  local _, text, _, offset = current_context()
  local nowait = not delimiter_boundary(text, offset)
  if x_input_nowait[buf] == nowait then
    return
  end
  local opts = vim.tbl_extend("force", map_opts, { nowait = nowait })
  vim.keymap.set("i", "x", boundary_input_mapping("x"), opts)
  x_input_nowait[buf] = nowait
end

local function map_unbound_boundary_inputs(buf, map_opts)
  for key in ("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"):gmatch(".") do
    local mapping = vim.api.nvim_buf_call(buf, function()
      return vim.fn.maparg(key, "i", false, true)
    end)
    if not mapping or next(mapping) == nil then
      if key == "x" then
        vim.keymap.set("i", "x", boundary_input_mapping("x"), map_opts)
        x_input_nowait[buf] = false
        update_x_input_mapping(buf, map_opts)
      else
        vim.keymap.set("i", key, boundary_input_mapping(key), map_opts)
      end
    end
  end
end

local function structural_mapping(key, action)
  return function()
    local handled = false
    for _ = 1, vim.v.count1 do
      local buf, text, roots, offset = current_context()
      local node = collection_at(roots, offset)
      if not node then
        if not handled and not delimiter_boundary(text, offset) then
          feed_key(key)
        end
        break
      end
      handled = true
      if not action(buf, text, node, roots, offset) then
        break
      end
    end
  end
end

local function contextual_mapping(key, action)
  return function()
    local buf, text, roots, offset = current_context()
    local node = containing_collection(roots, offset) or collection_at(roots, offset)
    if not node or not action(buf, text, node, roots, offset) then
      if not delimiter_boundary(text, offset) then
        feed_key(key)
      end
    end
  end
end

local function i_mapping()
  return function()
    local _, text, _, offset = current_context()
    if not delimiter_boundary(text, offset) then
      feed_key("i")
    else
      structural_mapping("i", format_collection())()
    end
  end
end

local function special_mapping(key, action)
  return function()
    local _, text, roots, offset = current_context()
    if collection_at(roots, offset) then
      action()
    elseif not delimiter_boundary(text, offset) then
      feed_key(key)
    end
  end
end

local function picker_mapping(key, action)
  return function()
    local _, text, roots, offset = current_context()
    if collection_at(roots, offset) then
      action()
    elseif not delimiter_boundary(text, offset) then
      feed_key(key)
    end
  end
end

local function install_edit_mappings(buf, map_opts)
  vim.keymap.set("i", "r", structural_mapping("r", raise), map_opts)
  vim.keymap.set("i", "<C-d>", structural_mapping("<C-d>", delete_form), map_opts)
  vim.keymap.set("i", "<Del>", structural_mapping("<Del>", delete_form), map_opts)
  vim.keymap.set("i", "S", structural_mapping("S", stringify), map_opts)
  vim.keymap.set("i", "/", structural_mapping("/", splice), map_opts)
  vim.keymap.set("i", "C", structural_mapping("C", convolute), map_opts)
  vim.keymap.set("i", "(", insert_pair("(", "(", ")"), map_opts)
  vim.keymap.set("i", "{", insert_pair("{", "{", "}"), map_opts)
  vim.keymap.set("i", "}", insert_pair("}", "[", "]", true), map_opts)
  vim.keymap.set("i", '"', insert_quote(), map_opts)
  vim.keymap.set("i", "i", i_mapping(), map_opts)
  vim.keymap.set("i", "O", structural_mapping("O", format_collection()), map_opts)
  vim.keymap.set("i", ";", structural_mapping(";", comment_form), map_opts)
  vim.keymap.set("i", "+", structural_mapping("+", join_collection), map_opts)
  vim.keymap.set("i", "<M-j>", contextual_mapping("<M-j>", split_collection), map_opts)

  vim.keymap.set("i", "xf", structural_mapping("xf", defn_to_fn), map_opts)
  vim.keymap.set("i", "xd", structural_mapping("xd", fn_to_defn), map_opts)

  vim.keymap.set("i", "xm", macroexpand_mapping("xm", false), map_opts)

  vim.keymap.set("i", "e", special_mapping("e", eval_form), map_opts)
  vim.keymap.set("i", "E", special_mapping("E", eval_insert), map_opts)
  vim.keymap.set("i", "xe", special_mapping("xe", eval_replace), map_opts)
  vim.keymap.set("i", "xr", special_mapping("xr", eval_replace), map_opts)

  vim.keymap.set("i", "D", structural_mapping("D", cut_form), map_opts)

  vim.keymap.set("i", "<M-.>", special_mapping("<M-.>", definition_at_cursor), map_opts)
  vim.keymap.set("i", "<M-,>", special_mapping("<M-,>", jump_back), map_opts)
  vim.keymap.set("i", "<C-1>", describe_symbol, map_opts)
  vim.keymap.set("i", "<C-2>", show_signature, map_opts)
end

local function install_navigation_mappings(buf, map_opts)
  vim.keymap.set("i", "h", navigation_mapping("h", horizontal_motion(-1)), map_opts)
  vim.keymap.set("i", "j", navigation_mapping("j", sibling_list_motion(1)), map_opts)
  vim.keymap.set("i", "k", navigation_mapping("k", sibling_list_motion(-1)), map_opts)
  vim.keymap.set("i", "l", navigation_mapping("l", horizontal_motion(1)), map_opts)
  vim.keymap.set("i", "f", navigation_mapping("f", flow_motion), map_opts)
  vim.keymap.set("i", "b", special_mapping("b", back_motion()), map_opts)
  vim.keymap.set("i", "]", navigation_mapping("]", forward_list_motion, true), map_opts)
  vim.keymap.set("i", "[", navigation_mapping("[", backward_list_motion, true), map_opts)
  vim.keymap.set("i", "a", picker_mapping("a", ace_symbol), map_opts)
  vim.keymap.set("i", "q", picker_mapping("q", ace_paren), map_opts)
  vim.keymap.set("i", "Q", picker_mapping("Q", ace_char), map_opts)
  vim.keymap.set("i", "g", picker_mapping("g", top_form_navigation), map_opts)
  vim.keymap.set("i", ">", structural_mapping(">", resize_list(">")), map_opts)
  vim.keymap.set("i", "<", structural_mapping("<", resize_list("<")), map_opts)
  vim.keymap.set("i", "s", structural_mapping("s", move_form(1)), map_opts)
  vim.keymap.set("i", "w", structural_mapping("w", move_form(-1)), map_opts)

  vim.keymap.set("i", "y", special_mapping("y", copy_form), map_opts)
  vim.keymap.set("i", "P", special_mapping("P", paste_form), map_opts)
  vim.keymap.set("i", "d", navigation_mapping("d", different_motion), map_opts)
  map_unbound_boundary_inputs(buf, map_opts)
end

function M.setup(opts)
  opts = opts or {}
  local group = vim.api.nvim_create_augroup("LispyNvim", { clear = true })

  local function set_edn_filetype(event)
    if vim.bo[event.buf].filetype ~= "" then
      return
    end
    vim.bo[event.buf].filetype = "edn"
  end

  local function attach(buf)
    if not vim.api.nvim_buf_is_valid(buf) or vim.b[buf].lispy_attached then
      return
    end
    if opts.mappings ~= false and vim.o.timeout and vim.o.timeoutlen < 2000 then
      vim.o.timeoutlen = 2000
    end
    vim.b[buf].lispy_attached = true
    local map_opts = { buffer = buf, silent = true, desc = "LispyNvim structural edit" }
    if opts.mappings ~= false then
      install_edit_mappings(buf, map_opts)
      install_navigation_mappings(buf, map_opts)
    end
    create_buffer_commands(buf)
    if opts.eval_mapping ~= false then
      vim.keymap.set("i", opts.eval_mapping or "<localleader>re", eval_form, {
        buffer = buf,
        silent = true,
        desc = "Evaluate form with the active REPL",
      })
    end
  end

  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = supported_filetypes,
    callback = function(event)
      attach(event.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
    group = group,
    pattern = "*.edn",
    callback = set_edn_filetype,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(event)
      motion_history[event.buf] = nil
      x_input_nowait[event.buf] = nil
    end,
  })
  vim.api.nvim_create_autocmd({ "InsertEnter", "CursorMovedI" }, {
    group = group,
    callback = function(event)
      if x_input_nowait[event.buf] ~= nil then
        vim.api.nvim_buf_call(event.buf, function()
          update_x_input_mapping(event.buf, { buffer = event.buf, silent = true, desc = "LispyNvim structural edit" })
        end)
      end
    end,
  })

  local buf = vim.api.nvim_get_current_buf()
  if supports_filetype(vim.bo[buf].filetype) then
    attach(buf)
  end
end

M._parse = parse
M._collection_at = collection_at
M._horizontal_motion = horizontal_motion
M._different_motion = different_motion
M._sibling_list_motion = sibling_list_motion
M._forward_list_motion = forward_list_motion
M._backward_list_motion = backward_list_motion
M._form_at = form_at

return M
