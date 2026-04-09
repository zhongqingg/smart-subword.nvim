local M = {}

-- 获取插件自身的根目录路径
local function get_plugin_root()
  local str = debug.getinfo(1).source:sub(2) -- 获取当前文件的路径
  -- 根据结构 lua/smart-subword/init.lua，向上退三级得到插件根目录
  return vim.fn.fnamemodify(str, ":h:h:h")
end

-- 默认配置
M.config = {
  -- 插件自带字典路径
  builtin_dict_dir = get_plugin_root() .. "/dict",
  -- 用户自定义字典路径 (放在 nvim 配置目录下)
  user_dict_dir = vim.fn.stdpath("config") .. "/dict",
  user_dict_name = "append.txt",
}

local dict_loaded = false
local loading = false
local load_callbacks = {}

-- ==================== 后台异步加载字典 ====================
local function load_dict_background()
  if dict_loaded or loading then return end
  loading = true
  
  vim.defer_fn(function()
    M.dict = {}
    
    -- 需要扫描的目录列表
    local dirs_to_scan = { M.config.builtin_dict_dir, M.config.user_dict_dir }
    local total = 0

    for _, dir in ipairs(dirs_to_scan) do
      if vim.fn.isdirectory(dir) == 1 then
        local files = vim.fn.glob(dir .. "/*.txt", false, true)
        for _, file in ipairs(files) do
          local ok, lines = pcall(vim.fn.readfile, file)
          if ok then
            -- 判断是否是最高优词典
            local is_append = file:match(M.config.user_dict_name .. "$")
            for _, line in ipairs(lines) do
              local trimmed = vim.trim(line)
              if trimmed ~= "" and not trimmed:match("^#") then
                local words = vim.split(trimmed:gsub("[, \t]+", " "), " ", { trimempty = true })
                for _, w in ipairs(words) do
                  local word = w:lower()
                  if #word >= 2 then
                    local weight = is_append and 2 or 1
                    M.dict[word] = math.max(M.dict[word] or 0, weight)
                    total = total + 1
                  end
                end
              end
            end
          end
        end
      end
    end
    dict_loaded = true
    loading = false
    vim.schedule(function()
      vim.notify("SmartSubword: 加载了 " .. total .. " 个词汇", vim.log.levels.INFO)
      for _, cb in ipairs(load_callbacks) do cb() end
      load_callbacks = {}
    end)
  end, 50)
end

local function with_dict_loaded(callback)
  if dict_loaded then callback() else
    table.insert(load_callbacks, callback)
    if not loading then load_dict_background() end
  end
end

-- ==================== 核心算法 ====================
local function find_best_segmentation(full_word)
local n = #full_word if n == 0 then return {}
end local lower = full_word : lower() local dp, parent = {}, {}
  for
    i = 0, n do dp[i] = -1; parent[i] = 0 end
  dp[0] = 0

  for i = 0, n - 1 do
    if dp[i] >= 0 then
      for j = i + 2, n do
        local sub = lower:sub(i + 1, j)
        local weight = M.dict and M.dict[sub]
        if weight then
          local bonus = (weight == 2) and 10000 or 0
          local score = dp[i] + bonus + (j - i) * (j - i)
          if score > dp[j] then
            dp[j] = score
            parent[j] = i
          end
        end
      end
      if dp[i] + 1 > dp[i+1] then
        dp[i+1] = dp[i] + 1
        parent[i+1] = i
      end
    end
  end

  local segments, curr = {}, n
  while curr > 0 do
    local p = parent[curr]
    table.insert(segments, 1, { start = p, ["end"] = curr, subword = full_word:sub(p + 1, curr) })
    curr = p
  end
  return segments
end

local function get_current_subword_range()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local line = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1] or ""
  if line == "" then return nil end

  local word_start = col
  while word_start > 0 and line:sub(word_start, word_start):match("[%w_]") do word_start = word_start - 1 end
  local word_end = col
  while word_end < #line and line:sub(word_end + 1, word_end + 1):match("[%w_]") do word_end = word_end + 1 end

  local full_word = line:sub(word_start + 1, word_end)
  if #full_word == 0 then return nil end

  local rel_col = col - word_start
  local segments = find_best_segmentation(full_word)
  local target_seg = nil
  for _, seg in ipairs(segments) do
    if rel_col >= seg.start and rel_col < seg["end"] then
      target_seg = seg
      break
    end
  end
  if not target_seg then
    target_seg = (#segments > 0 and rel_col >= segments[#segments]["end"]) and segments[#segments] 
                 or { start = 0, ["end"] = #full_word, subword = full_word }
  end

  return { row = row, start_col = word_start + target_seg.start, end_col = word_start + target_seg["end"], subword = target_seg.subword }
end

-- ==================== 导出函数 ====================

function M.delete_subword()
  with_dict_loaded(function()
    local info = get_current_subword_range()
    if info then vim.api.nvim_buf_set_text(0, info.row, info.start_col, info.row, info.end_col, { "" }) end
  end)
end

function M.change_subword()
  with_dict_loaded(function()
    local info = get_current_subword_range()
    if info then
      vim.api.nvim_buf_set_text(0, info.row, info.start_col, info.row, info.end_col, { "" })
      vim.api.nvim_win_set_cursor(0, { info.row + 1, info.start_col })
      vim.cmd("startinsert")
    end
  end)
end

function M.add_selection_to_dict()
  local v_pos, cur_pos = vim.fn.getpos("v"), vim.fn.getpos(".")
  local s_row, s_col, e_row, e_col = v_pos[2]-1, v_pos[3]-1, cur_pos[2]-1, cur_pos[3]
  if s_row > e_row or (s_row == e_row and s_col > e_col) then s_row, e_row = e_row, s_row; s_col, e_col = e_col, s_col end
  
  local lines = vim.api.nvim_buf_get_text(0, s_row, s_col, e_row, e_col, {})
  local word = vim.trim(table.concat(lines, "")):lower()
  if #word < 2 or word:match("[%s%p]") then return end

  -- 重点：确保写入的是 user_dict_dir 而不是插件目录
  if vim.fn.isdirectory(M.config.user_dict_dir) == 0 then vim.fn.mkdir(M.config.user_dict_dir, "p") end
  local file_path = M.config.user_dict_dir .. "/" .. M.config.user_dict_name
  
  local f = io.open(file_path, "a")
  if f then
    f:write(word .. "\n"); f:close()
    if not M.dict then M.dict = {} end
    M.dict[word] = 2
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", true)
    vim.notify("➕ SmartSubword: 已添加至用户词库 " .. word, vim.log.levels.INFO)
  end
end

function M.deduplicate_dict_files()
  local files = vim.fn.glob(M.config.dict_dir .. "/*.txt", false, true)
  local global_seen = {}
  for _, file in ipairs(files) do
    local ok, lines = pcall(vim.fn.readfile, file)
    if ok then
      local kept = {}
      for _, line in ipairs(lines) do
        local word = vim.trim(line):lower()
        if #word >= 2 and not global_seen[word] then
          global_seen[word] = true;
  table.insert(kept, word) end end table.sort(kept);
  vim.fn.writefile(kept, file) end end vim
      .notify("✅ SmartSubword: Deduplication complete",
              vim.log.levels.INFO) end

      function M.setup(opts) M.config =
      vim.tbl_deep_extend("force", M.config, opts or {})
          load_dict_background() vim.api.nvim_create_user_command(
              "SmartSubwordDeduplicate", M.deduplicate_dict_files, {}) end

      return M
