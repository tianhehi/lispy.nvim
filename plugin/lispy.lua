if vim.g.loaded_lispy then
  return
end
vim.g.loaded_lispy = true

require("lispy").setup()
