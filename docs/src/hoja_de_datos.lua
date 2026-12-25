-- De la hoja de datos de GitHub a la del PDF: el titulo, las figuras en PDF, los enlaces al repositorio y los filos de las tablas.
local web = "https://github.com/ChuchuTEA/radlink-130/blob/main/"
local seen = 0
local new_page = { ["Pines"] = true, ["Encapsulado propuesto"] = true, ["Valores eléctricos"] = true, ["SPI"] = true, ["Qué aguanta y qué no"] = true }
function Pandoc(doc)
  local out = pandoc.List()
  for i, b in ipairs(doc.blocks) do
    if b.t == "Header" and b.level == 1 then
      local t = pandoc.utils.stringify(b)
      local s = pandoc.utils.stringify(doc.blocks[i + 1])
      out:insert(pandoc.RawBlock("latex", "\\titulo{" .. t .. "}{" .. s .. "}"))
      seen = i + 1
    elseif i ~= seen then
      if b.t == "Header" then
        if new_page[pandoc.utils.stringify(b)] then out:insert(pandoc.RawBlock("latex", "\\clearpage")) end
        b.level = b.level - 1
      end
      out:insert(b)
    end
  end
  doc.blocks = out
  return doc:walk({
    Image = function(im) im.src = im.src:gsub("%.svg$", ".pdf"); im.attributes.width = "100%"; return im end,
    Link = function(l)
      if not l.target:match("^%a+:") then
        l.target = web .. (l.target:sub(1, 3) == "../" and l.target:sub(4) or "docs/" .. l.target)
      end
      return l
    end,
    Str = function(s)
      local n = s.text:match("^10²⁰(.*)$")
      if n then return pandoc.RawInline("latex", "10\\textsuperscript{20}" .. n) end
    end,
  })
end
