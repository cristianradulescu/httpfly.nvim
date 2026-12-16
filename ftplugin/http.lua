local config = require("httpfly.config")

local keys = require("httpfly.keys")

vim.wo.winbar = "%{%v:lua.require('httpfly.env').status()%}" .. (config.options.keymaps and keys.winbar_hint() or "")

keys.bind_editor(0)
