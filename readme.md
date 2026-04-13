
# Installation
## Lazy.nvim

```lua
{
  "zhongqingg/smart-subword.nvim",
  event = "VeryLazy",
  keys = {
    { "da", function() require("smart-subword").delete_subword() end, desc = "Smart Delete Subword" },
    { "ca", function() require("smart-subword").change_subword() end, desc = "Smart Change Subword" },
    { "aw", function() require("smart-subword").add_selection_to_dict() end, mode = "v", desc = "Add Selection to Dict" },
  },
}
```
