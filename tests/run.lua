vim.opt.rtp:prepend(vim.fn.getcwd())
package.path = vim.fn.getcwd() .. "/lua/?.lua;" .. package.path

local lispy = require("lispy")
local passed = 0

local function equal(actual, expected, label)
  assert(actual == expected, string.format("%s: expected %q, got %q", label, expected, actual))
  passed = passed + 1
end

local function set_buffer(text)
  if vim.fn.mode(1):match("^[vV\22i]") then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, "\n", { plain = true }))
  vim.bo.filetype = "clojure"
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  require("lispy").setup()
end

local function contents()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, true), "\n")
end

local function press(key)
  local mapping = vim.fn.maparg(key, "i", false, true)
  assert(mapping.buffer == 1 and type(mapping.callback) == "function", "missing Insert-mode mapping: " .. key)
  mapping.callback()
end

local function press_at(key, row, column)
  local original = vim.api.nvim_win_get_cursor
  vim.api.nvim_win_get_cursor = function(win)
    if win == 0 then
      return { row, column }
    end
    return original(win)
  end
  press(key)
  vim.api.nvim_win_get_cursor = original
end

local function press_capturing_feed(key)
  local original = vim.api.nvim_feedkeys
  local captured
  vim.api.nvim_feedkeys = function(keys)
    captured = keys
  end
  press(key)
  vim.api.nvim_feedkeys = original
  return captured
end

local original_buf = vim.api.nvim_get_current_buf()
local preexisting_filetype_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(preexisting_filetype_buf)
vim.bo[preexisting_filetype_buf].filetype = "clojure"
lispy.setup()
for _, key in ipairs({ "s", "w", "E" }) do
  local mapping = vim.fn.maparg(key, "i", false, true)
  assert(mapping.buffer == 1 and type(mapping.callback) == "function",
    "Lispy installs " .. key .. " when setup runs after the filetype is set")
  passed = passed + 1
end
vim.api.nvim_buf_delete(preexisting_filetype_buf, { force = true })
vim.api.nvim_set_current_buf(original_buf)

for _, filetype in ipairs({ "edn", "fennel", "scheme", "racket" }) do
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  lispy.setup()
  vim.bo[buf].filetype = filetype
  vim.api.nvim_exec_autocmds("FileType", { pattern = filetype })
  local mapping = vim.fn.maparg(">", "i", false, true)
  assert(mapping.buffer == 1 and type(mapping.callback) == "function",
    "Lispy attaches automatically to " .. filetype .. " buffers")
  passed = passed + 1
  vim.api.nvim_buf_delete(buf, { force = true })
end
vim.api.nvim_set_current_buf(original_buf)

local edn_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(edn_buf, "/tmp/deps.edn")
vim.api.nvim_set_current_buf(edn_buf)
lispy.setup()
vim.api.nvim_exec_autocmds("BufRead", { pattern = "*.edn" })
equal(vim.bo[edn_buf].filetype, "edn", "Lispy assigns the edn filetype to *.edn buffers")
local edn_mapping = vim.fn.maparg(">", "i", false, true)
assert(edn_mapping.buffer == 1 and type(edn_mapping.callback) == "function",
  "Lispy attaches automatically to *.edn buffers")
passed = passed + 1
vim.api.nvim_buf_delete(edn_buf, { force = true })
vim.api.nvim_set_current_buf(original_buf)

local original_timeout, original_timeoutlen = vim.o.timeout, vim.o.timeoutlen
vim.o.timeout = true
vim.o.timeoutlen = 100
set_buffer("(a)")
equal(vim.o.timeoutlen, 2000, "Lispy extends short mapping timeouts for x-prefixed commands")
vim.o.timeout, vim.o.timeoutlen = original_timeout, original_timeoutlen

set_buffer('(foo)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press(">")
equal(contents(), '(foo)', "backward barf keeps a list with no arguments unchanged")

set_buffer('(+ 1) 2')
vim.api.nvim_win_set_cursor(0, { 1, 5 })
press(">")
equal(contents(), '(+ 1 2)', "right slurp includes the next sibling after the closing delimiter")

set_buffer('1 (+ 2)')
vim.api.nvim_win_set_cursor(0, { 1, 2 })
press("<")
equal(contents(), '(1 + 2)', "left slurp includes the previous sibling before the opening delimiter")

set_buffer('(+ 1 2)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press(">")
equal(contents(), '+ (1 2)', "left barf moves the first element before the list")

set_buffer("(+\n  a\n  b)")
local old_shiftwidth = vim.bo.shiftwidth
vim.bo.shiftwidth = 3
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press(">")
equal(contents(), "+\n(a\n   b)", "left barf reformats the moved list at its new nesting level")
vim.bo.shiftwidth = old_shiftwidth

set_buffer("(+ 1 2) (* 3 4)")
vim.api.nvim_win_set_cursor(0, { 1, 8 })
press("<")
equal(contents(), "((+ 1 2) * 3 4)", "left slurp includes the previous sibling collection")
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "left slurp leaves the cursor before the expanded list")

set_buffer("(+ 1 2) (* 3 4)")
vim.api.nvim_win_set_cursor(0, { 1, 8 })
press(">")
equal(contents(), "(+ 1 2) * (3 4)", "left barf moves the list head before the remaining list")
equal(vim.api.nvim_win_get_cursor(0)[2], 10, "left barf leaves the cursor before the remaining list")

set_buffer('(+ 1 2)')
local original_get_cursor = vim.api.nvim_win_get_cursor
vim.api.nvim_win_get_cursor = function(win)
  if win == 0 then
    return { 1, 7 }
  end
  return original_get_cursor(win)
end
press("<")
vim.api.nvim_win_get_cursor = original_get_cursor
equal(contents(), '(+ 1) 2', "right barf moves the last element after the closing delimiter")

set_buffer("(comment)\n(+ 1 2)")
local original_shiftwidth = vim.bo.shiftwidth
vim.bo.shiftwidth = 3
vim.api.nvim_win_set_cursor(0, { 1, 8 })
local original_set_cursor = vim.api.nvim_win_set_cursor
local slurp_cursor
vim.api.nvim_win_set_cursor = function(win, position)
  if win == 0 then
    slurp_cursor = { position[1], position[2] }
  end
  return original_set_cursor(win, position)
end
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("a>", true, false, true), "xt", false)
vim.wait(20)
vim.api.nvim_win_set_cursor = original_set_cursor
vim.bo.shiftwidth = original_shiftwidth
equal(contents(), "(comment\n   (+ 1 2))", "right slurp brings the next-line form inside with indentation")
equal(slurp_cursor[1], 2, "right slurp leaves the cursor on the resulting form line")
equal(slurp_cursor[2], 11, "right slurp positions the Insert cursor after the new closing delimiter")

set_buffer("(comment)\n(+ 1\n    2)")
vim.bo.shiftwidth = 3
press_at(">", 1, 9)
equal(contents(), "(comment\n   (+ 1\n      2))", "right slurp reindents nested arguments using shiftwidth")
vim.bo.shiftwidth = original_shiftwidth

set_buffer('(comment)\n(+ "x\n  y")')
vim.bo.shiftwidth = 3
press_at(">", 1, 9)
equal(contents(), '(comment\n   (+ "x\n  y"))', "right slurp preserves multiline string contents")
vim.bo.shiftwidth = original_shiftwidth

set_buffer("(foo\n  bar)")
local original_indentexpr = vim.bo.indentexpr
vim.bo.indentexpr = "v:lnum == 2 ? 0 : 0"
press_at("<", 2, 6)
equal(contents(), "(foo)\nbar", "right barf uses the current indentexpr")
vim.bo.indentexpr = original_indentexpr

set_buffer('(foo (+ 1 2))')
vim.api.nvim_win_set_cursor(0, { 1, 5 })
press("r")
equal(contents(), '(+ 1 2)', "raise child form")

set_buffer('(foo (+ 1 2))')
vim.api.nvim_win_set_cursor(0, { 1, 5 })
press("/")
equal(contents(), '(foo + 1 2)', "splice collection")

set_buffer('#:foo{:a 1}')
vim.api.nvim_win_set_cursor(0, { 1, 5 })
press("/")
equal(contents(), ':a 1', "splice removes a namespaced map prefix with its opener")

set_buffer('#{1 2}')
vim.api.nvim_win_set_cursor(0, { 1, 1 })
press("/")
equal(contents(), '1 2', "splice removes a set literal prefix with its opener")

set_buffer('(+ 1 2)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("S")
equal(contents(), '"(+ 1 2)"', "stringify collection")

set_buffer('(foo (inner 1 2))')
vim.api.nvim_win_set_cursor(0, { 1, 5 })
press("C")
equal(contents(), '(inner (foo 1 2))', "convolute nested calls")

set_buffer('(a) (b)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("s")
equal(contents(), '(b) (a)', "move form down")
press("w")
equal(contents(), '(a) (b)', "move form up")

set_buffer('(defn add [x y] (+ x y))')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("xf")
equal(contents(), '(fn [x y] (+ x y))', "convert defn to fn")

local old_input = vim.ui.input
vim.ui.input = function(_, callback)
  callback("add")
end
set_buffer('(fn [x] (+ x 1))')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("xd")
equal(contents(), '(defn add [x] (+ x 1))', "convert fn to named defn")
vim.ui.input = old_input

set_buffer('(foo    bar)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("O")
equal(contents(), '(foo bar)', "format on one line")

set_buffer('(a b)')
vim.api.nvim_win_set_cursor(0, { 1, 3 })
press("<M-j>")
equal(contents(), '(a) (b)', "split collection at cursor")

set_buffer('(a) (b)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("+")
equal(contents(), '(a b)', "join adjacent collections")

set_buffer('(a)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("(")
equal(contents(), '()(a)', "insert balanced pair on a structural position")
equal(vim.api.nvim_win_get_cursor(0)[2], 1, "paired insertion places the cursor inside the empty list")
for _, key in ipairs({ "i", "c" }) do
  assert(press_capturing_feed(key) == vim.api.nvim_replace_termcodes(key, true, false, true),
    key .. " remains typeable inside the pair inserted by Lispy")
  equal(contents(), '()(a)', key .. " does not edit the empty pair interior")
end

set_buffer("()")
vim.api.nvim_win_set_cursor(0, { 1, 1 })
press('"')
equal(contents(), '("")', "quote inserts a pair inside a list")
equal(vim.api.nvim_win_get_cursor(0)[2], 2, "quote leaves the cursor between the inserted quotes")

set_buffer('("foo")')
vim.api.nvim_win_set_cursor(0, { 1, 5 })
press('"')
equal(contents(), '("foo")', "quote skips the existing string closer")
equal(vim.api.nvim_win_get_cursor(0)[2], 6, "quote moves past the existing string closer")

set_buffer('(+ 1 2)')
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("y")
equal(vim.fn.getreg('"'), '(+ 1 2)', "y copies the current form")

local original_clipboard = vim.o.clipboard
local original_unnamed = vim.fn.getreginfo('"')
local original_plus = vim.fn.getreginfo('+')
vim.o.clipboard = "unnamedplus"
set_buffer('(+ 1 2)')
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("iy<Esc>p", true, false, true), "xt", false)
equal(contents(), '((+ 1 2)+ 1 2)', "y makes the copied form available to native p with unnamedplus")
vim.o.clipboard = original_clipboard
vim.fn.setreg('"', original_unnamed)
vim.fn.setreg('+', original_plus)

set_buffer("(x y)")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("P")
equal(contents(), "(+ 1 2)", "P replaces the current form with the unnamed register")

set_buffer("(a)")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("<C-d>")
equal(contents(), "", "<C-d> deletes the current form")

set_buffer("(+ 1 2)")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("iD<Esc>", true, false, true), "xt", false)
equal(contents(), "", "D deletes the current form from its opening delimiter")
equal(vim.fn.getreg('"'), "(+ 1 2)", "D copies the deleted form into the unnamed register")

set_buffer("(+ 1 2)")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("AD<Esc>", true, false, true), "xt", false)
equal(contents(), "", "D deletes the current form from its closing delimiter")
equal(vim.fn.getreg('"'), "(+ 1 2)", "D copies the deleted form from its closing delimiter")

set_buffer("((a) (b))")
vim.api.nvim_win_set_cursor(0, { 1, 1 })
press("j")
equal(vim.api.nvim_win_get_cursor(0)[2], 5, "j moves to the next sibling list, not into its child")
press("k")
equal(vim.api.nvim_win_get_cursor(0)[2], 1, "k moves to the previous sibling list")
vim.api.nvim_win_set_cursor(0, { 1, 5 })
assert(press_capturing_feed("j") == nil, "j at the last sibling does not insert a character")
equal(vim.api.nvim_win_get_cursor(0)[2], 5, "j at the last sibling stays put")
vim.api.nvim_win_set_cursor(0, { 1, 1 })
assert(press_capturing_feed("k") == nil, "k at the first sibling does not insert a character")
equal(vim.api.nvim_win_get_cursor(0)[2], 1, "k at the first sibling stays put")

local motion_roots = lispy._parse("((a) (b) x (c))")
local next_list = lispy._sibling_list_motion(1)
assert(next_list(nil, nil, motion_roots, 2) == 6, "j selects the next same-level list opening")
assert(next_list(nil, nil, motion_roots, 1) == 1, "j does not descend into the current list")
assert(next_list(nil, nil, motion_roots, 3) == nil, "j is inactive inside a form")
local previous_list = lispy._sibling_list_motion(-1)
assert(previous_list(nil, nil, motion_roots, 15) == 9, "k selects the previous sibling list after its closing delimiter")
assert(previous_list(nil, nil, motion_roots, 2) == 2, "k stays at the first sibling boundary")
passed = passed + 5

local list_text = "(a (b) c) (d)"
local list_roots = lispy._parse(list_text)
local outer_list = list_roots[1]
local inner_list = outer_list.children[2]
local forward_list = lispy._forward_list_motion
local backward_list = lispy._backward_list_motion
assert(forward_list(nil, list_text, list_roots, outer_list.open) == outer_list.close + 1,
  "] moves from an opening delimiter past its matching close")
assert(forward_list(nil, list_text, list_roots, inner_list.open) == inner_list.close + 1,
  "] moves past the current nested collection")
assert(backward_list(nil, list_text, list_roots, inner_list.open) == outer_list.children[1].finish + 1,
  "[ moves to the previous same-level atom")
assert(backward_list(nil, list_text, list_roots, inner_list.close + 1) == inner_list.open,
  "[ moves from after a closing delimiter to before its opener")
assert(forward_list(nil, list_text, list_roots, outer_list.children[1].start) == inner_list.close + 1,
  "] skips a sibling collection to after its close")
assert(backward_list(nil, list_text, list_roots, outer_list.children[3].start) == inner_list.open,
  "[ enters a previous collection at its opener")
assert(forward_list(nil, list_text, list_roots, outer_list.children[3].start) == outer_list.close + 1,
  "] falls back to the enclosing list boundary when there is no next sibling")
assert(backward_list(nil, list_text, list_roots, outer_list.children[1].start) == outer_list.open,
  "[ falls back to the enclosing list boundary when there is no previous sibling")

local vector_text = "[1 2 3 4 5]"
local vector_roots = lispy._parse(vector_text)
local vector = vector_roots[1]
local third = vector.children[3]
assert(forward_list(nil, vector_text, vector_roots, third.start) == vector.children[4].finish + 1,
  "] moves after the sibling atom 4")
assert(backward_list(nil, vector_text, vector_roots, third.start) == vector.children[2].finish + 1,
  "[ moves after the sibling atom 2")
assert(forward_list(nil, vector_text, vector_roots, third.finish + 1) == vector.children[4].finish + 1,
  "] advances from after 3 to after 4")
assert(forward_list(nil, vector_text, vector_roots, vector.children[4].finish + 1) == vector.children[5].finish + 1,
  "] advances from after 4 to after 5")
assert(forward_list(nil, vector_text, vector_roots, vector.children[5].finish + 1) == vector.close + 1,
  "] exits the vector after its last element")
assert(backward_list(nil, vector_text, vector_roots, vector.children[2].finish + 1) == vector.children[1].finish + 1,
  "[ moves from after 2 to after 1")
assert(backward_list(nil, vector_text, vector_roots, vector.children[1].finish + 1) == vector.open,
  "[ exits before the vector opener after its first element")
assert(forward_list(nil, vector_text, vector_roots, vector.children[5].start) == vector.close + 1,
  "] falls back to the vector close after its last element")
assert(backward_list(nil, vector_text, vector_roots, vector.children[1].start) == vector.open,
  "[ falls back to the vector open before its first element")
passed = passed + 17

set_buffer("((a) (b))")
local original_get_cursor = vim.api.nvim_win_get_cursor
vim.api.nvim_win_get_cursor = function(win)
  if win == 0 then
    return { 1, 8 }
  end
  return original_get_cursor(win)
end
press("k")
vim.api.nvim_win_get_cursor = original_get_cursor
equal(vim.api.nvim_win_get_cursor(0)[2], 4, "k preserves the after-closing side of a sibling list")

local move_left = lispy._horizontal_motion(-1)
local move_right = lispy._horizontal_motion(1)
local horizontal_text = "(a b c)"
local horizontal_roots = lispy._parse(horizontal_text)
assert(move_right(nil, horizontal_text, horizontal_roots, 1) == 8,
  "l moves from before an opener to after its matching closer")
assert(move_left(nil, horizontal_text, horizontal_roots, 8) == 1,
  "h moves from after a closer to before its matching opener")
assert(move_left(nil, horizontal_text, horizontal_roots, 1) == 1, "h does not climb to a parent list from its opening boundary")
assert(move_right(nil, horizontal_text, horizontal_roots, 8) == 8, "l stops at the closing boundary")
assert(move_left(nil, horizontal_text, horizontal_roots, 2) == nil, "h is inactive inside a form")
assert(move_right(nil, horizontal_text, horizontal_roots, 2) == nil, "l is inactive inside a form")
local nested_horizontal_roots = lispy._parse("((a) (b))")
local nested_outer = nested_horizontal_roots[1]
local nested_inner = nested_outer.children[1]
assert(move_right(nil, "((a) (b))", nested_horizontal_roots, nested_inner.open) == nested_inner.close + 1,
  "l crosses only the current nested list")
assert(move_left(nil, "((a) (b))", nested_horizontal_roots, nested_inner.close + 1) == nested_inner.open,
  "h returns across the same nested list")
assert(move_left(nil, "((a) (b))", nested_horizontal_roots, nested_inner.open) == nested_outer.open,
  "h climbs to the parent opening boundary")
assert(move_right(nil, "((a) (b))", nested_horizontal_roots, nested_inner.close + 1) == nested_outer.close + 1,
  "l climbs to the parent closing boundary")
local adjacent_text = "(long)(b)"
local adjacent_roots = lispy._parse(adjacent_text)
local previous_list, next_list = adjacent_roots[1], adjacent_roots[2]
local adjacent_boundary = previous_list.close + 1
assert(move_left(nil, adjacent_text, adjacent_roots, adjacent_boundary) == previous_list.open,
  "h chooses the closing delimiter immediately to its left")
assert(move_right(nil, adjacent_text, adjacent_roots, adjacent_boundary) == next_list.close + 1,
  "l chooses the opening delimiter immediately to its right")
local different = lispy._different_motion
assert(different(nil, adjacent_text, adjacent_roots, adjacent_boundary) == previous_list.open,
  "d switches from a shared boundary to the previous sexp side")
local unmatched_text = "("
local unmatched_roots = lispy._parse(unmatched_text)
assert(move_right(nil, unmatched_text, unmatched_roots, 1) == 1,
  "l is a no-op at an unmatched opening delimiter")
assert(different(nil, unmatched_text, unmatched_roots, 1) == 1,
  "d is a no-op when the current sexp has no opposite side")
passed = passed + 15

set_buffer("(a b c)")
press("]")
equal(vim.api.nvim_win_get_cursor(0)[2], 6, "] moves across a list")
local original_get_cursor = vim.api.nvim_win_get_cursor
vim.api.nvim_win_get_cursor = function(win)
  if win == 0 then
    return { 1, 7 }
  end
  return original_get_cursor(win)
end
press("[")
vim.api.nvim_win_get_cursor = original_get_cursor
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "[ moves back to a list opening")

set_buffer("(foo bar)")
press("d")
equal(vim.api.nvim_win_get_cursor(0)[2], 8, "d switches to the closing side")
local original_get_cursor = vim.api.nvim_win_get_cursor
vim.api.nvim_win_get_cursor = function(win)
  if win == 0 then
    return { 1, 9 }
  end
  return original_get_cursor(win)
end
press("d")
vim.api.nvim_win_get_cursor = original_get_cursor
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "d switches back to the opening side")

set_buffer("alpha")
vim.api.nvim_win_set_cursor(0, { 1, 2 })
vim.api.nvim_exec_autocmds("CursorMovedI", { buffer = 1 })
assert(vim.fn.maparg("x", "i", false, true).nowait == 1, "x is immediate at ordinary positions")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("ix", true, false, true), "xt", false)
equal(contents(), "alxpha", "x inserts immediately at an ordinary position")
set_buffer("(alpha)")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.api.nvim_exec_autocmds("CursorMovedI", { buffer = 1 })
assert(vim.fn.maparg("x", "i", false, true).nowait == 0, "x waits for prefixed commands at a delimiter boundary")
set_buffer("(defn f [] 1)")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("ixf", true, false, true), "xt", false)
equal(contents(), "(fn [] 1)", "x-prefixed commands still work at delimiter boundaries")

set_buffer("()")
vim.api.nvim_win_set_cursor(0, { 1, 1 })
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("ii", true, false, true), "xt", false)
vim.wait(20)
equal(contents(), "(i)", "i is inserted inside an empty list through the real Insert mapping")

set_buffer("(a (b) (c) (d))")
press("f")
press("f")
press("f")
equal(vim.api.nvim_win_get_cursor(0)[2], 11, "f traverses successive list delimiters")

set_buffer("(a)")
for _, key in ipairs({ "j", "k", "f", ">", "<", "r", "n", "c" }) do
  assert(press_capturing_feed(key) == nil, key .. " at a boundary without a target is a no-op")
  equal(vim.api.nvim_win_get_cursor(0)[2], 0, key .. " stays at the boundary when no target exists")
end

set_buffer("(alpha beta)")
vim.api.nvim_win_set_cursor(0, { 1, 2 })
for _, key in ipairs({
  "h", "j", "k", "l", "f", "b", "r", "S", "C", "s", "w", "c", "(", "{",
  "i", "O", ";", "+", "<M-j>", "xf", "xd", "xm", "xe", "xr",
  "e", "E", "F", "g", "G", "D", "<M-.>", "<M-,>", "a", "q",
  "Q", ">", "<", "n", "y", "P", "d",
}) do
  local fed = press_capturing_feed(key)
  equal(fed, vim.api.nvim_replace_termcodes(key, true, false, true), key .. " remains typeable inside a form")
end

local empty_list_keys = {
  "h", "j", "k", "l", "f", "b", "r", "<C-d>", "<Del>", "S", "C", "s", "w", "c", "(", "{",
  "i", "O", ";", "+", "<M-j>", "xf", "xd", "xm", "xe", "xr",
  "e", "E", "F", "g", "G", "D", "<M-.>", "<M-,>", "a", "q",
  "Q", ">", "<", "n", "y", "P", "d", "o", "p", "t", "u", "v", "x", "z",
  "A", "B", "I", "J", "K", "L", "N", "R", "T", "U", "V", "W", "X", "Y", "Z",
  "0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
}
for _, key in ipairs(empty_list_keys) do
  set_buffer("()")
  vim.api.nvim_win_set_cursor(0, { 1, 1 })
  local fed = press_capturing_feed(key)
  equal(fed, vim.api.nvim_replace_termcodes(key, true, false, true), key .. " remains typeable inside an empty list")
  equal(contents(), "()", key .. " does not edit an empty list from its interior")
end
set_buffer("()")
vim.api.nvim_win_set_cursor(0, { 1, 1 })
local original_feedkeys = vim.api.nvim_feedkeys
local fallback_mode
vim.api.nvim_feedkeys = function(_, mode)
  fallback_mode = mode
end
press("r")
vim.api.nvim_feedkeys = original_feedkeys
equal(fallback_mode, "nti", "fallback keys are typed, non-remappable, and prioritized")

local unbound_boundary_keys = {
  "c", "n", "o", "p", "t", "u", "v", "x", "z", "A", "B", "I", "J", "K", "L",
  "N", "R", "T", "U", "V", "W", "X", "Y", "Z", "0", "1", "2", "3", "4",
  "5", "6", "7", "8", "9",
}
set_buffer("()")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
for _, key in ipairs(unbound_boundary_keys) do
  assert(press_capturing_feed(key) == nil, key .. " is blocked at a structural boundary")
  equal(contents(), "()", key .. " does not insert an unbound character at a structural boundary")
end

set_buffer("abc")
for _, key in ipairs({ "[", "]" }) do
  assert(press_capturing_feed(key) == nil, key .. " remains reserved for structural navigation")
  passed = passed + 1
end
set_buffer("(alpha beta)")
vim.api.nvim_win_set_cursor(0, { 1, 2 })
press("[")
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "[ navigates from inside a form")
press("]")
equal(vim.api.nvim_win_get_cursor(0)[2], 11, "] navigates from inside a form")

set_buffer("abc")
vim.api.nvim_win_set_cursor(0, { 1, 1 })
press("}")
equal(contents(), "a[]bc", "} inserts [] as the bracket-key workaround")

set_buffer("(a (b)) (c)")
press("f")
equal(vim.api.nvim_win_get_cursor(0)[2], 3, "f flows to the next opening delimiter")

set_buffer("abc")
for _, key in ipairs({ "j", ">", "<", "s", "e", "y", "P", "xf", "xd", "xm", "xe", "xr", "g", "<M-.>" }) do
  assert(vim.fn.maparg(key, "i", false, true).buffer == 1, "Lispy maps " .. key .. " in Insert mode")
  assert(vim.fn.maparg(key, "n", false, true).buffer ~= 1, "Lispy leaves Normal-mode " .. key .. " untouched")
  assert(vim.fn.maparg(key, "x", false, true).buffer ~= 1, "Lispy leaves Visual-mode " .. key .. " untouched")
end

local original_flash = package.loaded.flash
local original_select = vim.ui.select
local flash_calls = 0
local expected_flash_positions
local flash_selection_index = 2
package.loaded.flash = {
  jump = function(opts)
    flash_calls = flash_calls + 1
    assert(opts.label.after and opts.label.min_pattern_length == 0, "Flash shows labels immediately at every target")
    assert(opts.jump.pos == "range", "Flash can label the target currently under the cursor")
    assert(opts.pattern == "." and type(opts.matcher) == "function" and not opts.filter,
      "Flash receives scoped ace matches")
    local search_pattern, skipped_pattern = opts.search.mode(opts.pattern)
    assert(search_pattern == "." and skipped_pattern == "\\%$", "Flash preserves labels for wildcard matches")
    local win = vim.api.nvim_get_current_win()
    local matches = opts.matcher(win, {}, {})
    assert(#matches >= 2, "Flash receives the scoped ace targets")
    if expected_flash_positions then
      assert(opts.search.wrap, "top-level Flash navigation includes targets before the cursor")
      equal(#matches, #expected_flash_positions, "Flash receives only the expected top-level targets")
      for index, position in ipairs(expected_flash_positions) do
        equal(matches[index].pos[1], position[1], "Flash top-level target row " .. index)
        equal(matches[index].pos[2], position[2], "Flash top-level target column " .. index)
      end
      expected_flash_positions = nil
    end
    opts.action(matches[flash_selection_index], { hide = function() end })
  end,
}
vim.ui.select = function()
  error("ace navigation must not use vim.ui.select")
end

set_buffer("(foo bar)")
press("a")
equal(vim.api.nvim_win_get_cursor(0)[2], 8, "a uses Flash to jump to the end of a chosen symbol")
equal(vim.fn.mode(1):sub(1, 1), "n", "a navigates without entering Visual mode")

set_buffer("(x (+ 1) [2])")
press("q")
equal(vim.api.nvim_win_get_cursor(0)[2], 3, "q uses Flash to jump to a chosen list")

set_buffer("(outer (inner)) (next) [last]")
vim.api.nvim_win_set_cursor(0, { 1, 7 })
press("g")
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "g from a nested opener jumps to the top-level opener")
expected_flash_positions = { { 1, 0 }, { 1, 16 }, { 1, 23 } }
press("g")
equal(vim.api.nvim_win_get_cursor(0)[2], 16, "g at a top-level opener uses Flash to choose a visible top-level form")

set_buffer("(outer (inner)) (next) [last]")
vim.api.nvim_win_set_cursor(0, { 1, 16 })
expected_flash_positions = { { 1, 0 }, { 1, 16 }, { 1, 23 } }
flash_selection_index = 1
press("g")
flash_selection_index = 2
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "g can jump to a top-level form before the cursor")

set_buffer("(outer (inner)) (next)")
vim.api.nvim_win_set_cursor(0, { 1, 14 })
press("g")
equal(vim.api.nvim_win_get_cursor(0)[2], 0, "g after a nested closer jumps to the top-level opener")

set_buffer("(one)\n(two)\n(three)\n(four)")
local original_line = vim.fn.line
vim.fn.line = function(expression)
  if expression == "w0" then
    return 2
  elseif expression == "w$" then
    return 3
  end
  return original_line(expression)
end
expected_flash_positions = { { 2, 0 }, { 3, 0 } }
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("g")
vim.fn.line = original_line
equal(vim.api.nvim_win_get_cursor(0)[1], 3, "g Flash selection includes only top-level forms visible on screen")

set_buffer("(x y)")
press("Q")
equal(vim.api.nvim_win_get_cursor(0)[2], 1, "Q uses Flash to jump to a chosen character")
equal(flash_calls, 6, "all ace commands use Flash")
vim.ui.select = original_select
package.loaded.flash = original_flash

for _, key in ipairs({ ">", "<" }) do
  set_buffer("(outer (+ 1) 2)")
  vim.api.nvim_win_set_cursor(0, { 1, 2 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("i" .. key, true, false, true), "xt", false)
  equal(contents(), "(o" .. key .. "uter (+ 1) 2)", key .. " inserts literally away from delimiters")
end

set_buffer("(outer (+ 1) 2)")
vim.api.nvim_win_set_cursor(0, { 1, 7 })
press("s")
equal(contents(), "(outer 2 (+ 1))", "s moves the form under the cursor to its next sibling")
press_at("y", 1, 9)
equal(vim.fn.getreg('"'), "(+ 1)", "y copies the current form after a structural move")

set_buffer("(outer (+ 1) 2)")
vim.api.nvim_win_set_cursor(0, { 1, 7 })
press_at("y", 1, 7)
equal(vim.fn.getreg('"'), "(+ 1)", "y copies a form into the unnamed register")
set_buffer("(outer (x y))")
vim.api.nvim_win_set_cursor(0, { 1, 7 })
press_at("P", 1, 0)
equal(contents(), "(+ 1)", "P replaces the current form from the unnamed register")

set_buffer("(a)")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press(";")
equal(contents(), "#_(a)", "semicolon toggles reader discard")
vim.api.nvim_win_set_cursor(0, { 1, 2 })
press(";")
equal(contents(), "(a)", "semicolon removes reader discard")

local parsed = lispy._parse('(comment "(not a form)") ; (ignored)\n#{"}" [1 2]}')
assert(#parsed == 2, "comments and strings must not create spurious forms")
assert(parsed[2].kind == "collection" and parsed[2].children[1].kind == "string", "set literals and strings must parse as collections and literals")
passed = passed + 2
local reader_forms = lispy._parse('#:app{:id 1} #inst "2020-01-01" #?(:clj (ok))')
assert(#reader_forms == 3, "namespaced maps, tagged literals, and reader conditionals parse as forms")
passed = passed + 1

local evaluated
vim.api.nvim_create_user_command("ConjureEval", function(opts)
  evaluated = {
    line1 = opts.line1,
    line2 = opts.line2,
    start = vim.api.nvim_buf_get_mark(0, "<"),
    finish = vim.api.nvim_buf_get_mark(0, ">"),
  }
end, { range = true })
set_buffer("(+ 1 2)")
original_get_cursor = vim.api.nvim_win_get_cursor
vim.api.nvim_win_get_cursor = function(win)
  if win == 0 then
    return { 1, 7 }
  end
  return original_get_cursor(win)
end
press("e")
vim.api.nvim_win_get_cursor = original_get_cursor
assert(evaluated, "e evaluates the form when the Insert cursor is after its closing delimiter")
equal(evaluated.line1, 1, "e after a closing delimiter selects the form line")
equal(evaluated.start[2], 0, "e after a closing delimiter starts at the form's opening")
equal(evaluated.finish[2], 6, "e after a closing delimiter includes the closing delimiter")

set_buffer("(+ 1 2)\n(+ 3 4)")
vim.api.nvim_win_set_cursor(0, { 1, 3 })
vim.cmd("LispyEval")
assert(evaluated, ":LispyEval must delegate to ConjureEval")
equal(evaluated.line1, 1, "Conjure selection starts on form line")
equal(evaluated.line2, 1, "Conjure selection ends on form line")
equal(evaluated.start[2], 0, "Conjure selection starts at first form character")
equal(evaluated.finish[2], 6, "Conjure selection ends at closing delimiter")
passed = passed + 1

local conjure_calls = {}
package.loaded["conjure.eval"] = {
  ["eval-str"] = function(opts)
    conjure_calls[#conjure_calls + 1] = opts
  end,
}
set_buffer("(do\n  (+ 1 2))")
vim.api.nvim_win_set_cursor(0, { 2, 2 })
press("E")
equal(conjure_calls[1].code, "(+ 1 2)", "E submits the current form through Conjure")
conjure_calls[1]["on-result"]("3")
equal(contents(), "(do\n  (+ 1 2)\n  3)", "E inserts the sibling result on the next indented line")

set_buffer("(+ 1 2)")
local original_get_cursor = vim.api.nvim_win_get_cursor
vim.api.nvim_win_get_cursor = function(win)
  if win == 0 then
    return { 1, 7 }
  end
  return original_get_cursor(win)
end
press("E")
vim.api.nvim_win_get_cursor = original_get_cursor
equal(conjure_calls[2].code, "(+ 1 2)", "E evaluates the current form from after its closing delimiter")
conjure_calls[2]["on-result"]("3")
equal(contents(), "(+ 1 2)\n3", "E inserts a sibling result on the next line after the closing delimiter")

set_buffer("(+ 1 2)")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
press("xe")
equal(conjure_calls[3].code, "(+ 1 2)", "xe submits the current form through Conjure")
conjure_calls[3]["on-result"]("3")
equal(contents(), "3", "xe replaces the form with the Conjure result")

set_buffer("(outer\n  (macro-call arg))")
vim.api.nvim_win_set_cursor(0, { 2, 2 })
press("xm")
equal(
  conjure_calls[4].code,
  "(macroexpand-1 '(macro-call arg))",
  "xm requests one-step expansion through Conjure"
)
assert(conjure_calls[4].range == nil, "xm must not pass a range to Conjure")
passed = passed + 1
conjure_calls[4]["on-result"]("(when ready\n  (do\n    (step 1)\n    (step 2))\n  final)")
equal(
  contents(),
  "(outer\n  (macro-call arg)\n  (when ready\n        (do (step 1) (step 2))\n        final))",
  "xm formats only the outer expansion and aligns sibling arguments"
)

vim.api.nvim_out_write(string.format("ok - %d assertions\n", passed))
