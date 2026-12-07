-- RUIN Exchange: selling with profit in mind
-- From what you paid (Avg. cost paid, CostBasis.lua): the lowest auction
-- price that still covers it after the house's cut and the deposit. It's on
-- the item's tooltip, and beside the price when you post the item on the
-- auction house (green when your price clears it, amber when it doesn't).
-- In a profession window, a recipe whose product sells on the auction house
-- for more than its reagents cost (RUIN prices, after the cut and deposit)
-- shows the profit next to its price per point.
local ADDON, ns = ...
local R = RUIN_API
if not R or (R.apiLevel or 1) < 8 then return end
local W = R.Widgets
local C = W.COLORS

local P = {}
ns.Profit = P

local function M() return R:GetModule("Exchange") end

local function sellPrice(id)
    if not GetItemInfo then return 0 end
    return tonumber((select(11, GetItemInfo(id)))) or 0
end

-- the lowest price for one that brings in at least `paid` after the cut and deposit
function P.BreakEven(id, paid, sell)
    local m = M()
    paid = tonumber(paid)
    if not (m and m.AHNet and paid and paid > 0) then return nil end
    sell = tonumber(sell) or sellPrice(id)
    -- net = floor(unit * 0.95) - max(1, floor(sell * 0.15)): start from the exact answer and step up
    local deposit = math.max(1, math.floor(sell * 0.15))
    local unit = math.max(1, math.floor((paid + deposit) / 0.95))
    while m.AHNet(unit, 1, sell) < paid do unit = unit + 1 end
    return unit
end

---------------------------------------------------------------------------
-- Craft profit
---------------------------------------------------------------------------
function P.ModernOutput(recipeID)
    if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic and recipeID) then return nil end
    local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if not ok or type(sch) ~= "table" or not sch.outputItemID then return nil end
    return sch.outputItemID, tonumber(sch.quantityMin) or 1
end

local function idOf(link) return link and tonumber(tostring(link):match("item:(%d+)")) end

function P.ClassicOutput(index)
    local id = idOf(GetTradeSkillItemLink and GetTradeSkillItemLink(index))
    if not id then return nil end
    local made = GetTradeSkillNumMade and GetTradeSkillNumMade(index)
    return id, tonumber(made) or 1
end

function P.CraftOutput(index)
    local id = idOf(GetCraftItemLink and GetCraftItemLink(index))
    return id, 1
end

-- profit from crafting once and selling the result on the auction house,
-- or nil when a price is missing (or the product can't be auctioned: soulbound)
function P.CraftProfit(product, made, reagents)
    local m = M()
    if not (m and product and reagents and #reagents > 0 and m.CraftCost and m.ExpectedPrice and m.AHNet) then return nil end
    if GetItemInfo then
        local bind = select(14, GetItemInfo(product))
        if bind == 1 then return nil end              -- binds when picked up
    end
    local cost, missing = m.CraftCost(reagents)
    if #missing > 0 then return nil end
    local price = m.ExpectedPrice(product)
    if not price then return nil end
    local net = m.AHNet(price, made or 1, sellPrice(product))
    return net - cost, net, cost
end

-- the profession row's text with the profit after it (when there is one)
function P.Append(text, reagents, product, made)
    local profit = P.CraftProfit(product, made, reagents)
    if not profit or profit <= 0 then return text end
    local tag = C.good .. "+" .. (M().ShortMoney and M().ShortMoney(profit) or W.Money(profit)) .. "|r"
    return text and (text .. "  " .. tag) or tag
end

---------------------------------------------------------------------------
-- The auction house sell frame: "No loss at 1g 20s" beside the price
---------------------------------------------------------------------------
local label, watched
local function sellItemId(frame)
    local loc = frame and frame.GetItem and frame:GetItem()
    if loc and C_Item and C_Item.GetItemID then
        local ok, id = pcall(C_Item.GetItemID, loc)
        if ok then return id end
    end
    return nil
end

local function amount(frame)
    local input = frame and frame.PriceInput
    if input and input.GetAmount then
        local ok, v = pcall(input.GetAmount, input)
        if ok then return tonumber(v) end
    end
    return nil
end

function P.SellText(id, price)
    local paid = ns.Cost and ns.Cost.Get(id)
    local even = paid and P.BreakEven(id, paid)
    if not even then return nil end
    local good = price and price >= even
    return (good and C.good or C.warn) .. "No loss at " .. W.Money(even) .. "|r" .. C.dim .. " (you paid " .. W.Money(paid) .. ")|r"
end

local function update()
    local ah = rawget(_G, "AuctionHouseFrame")
    local frame
    for _, f in ipairs({ ah and ah.CommoditiesSellFrame, ah and ah.ItemSellFrame }) do
        if f and f.IsShown and f:IsShown() then frame = f end
    end
    local id = frame and sellItemId(frame)
    local text = id and P.SellText(id, amount(frame))
    if not text then if label then label:Hide() end return end
    if not label or label:GetParent() ~= frame then
        label = label or frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetParent(frame)
    end
    label:ClearAllPoints()
    local anchor = frame.PriceInput or frame
    label:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    label:SetText(text)
    label:Show()
end
P.UpdateSellFrame = update

function P.Init()
    if watched then return end
    local ah = rawget(_G, "AuctionHouseFrame")
    if not ah then return end
    watched = CreateFrame("Frame", nil, ah)
    local since = 0
    watched:SetScript("OnUpdate", function(_, dt)
        since = since + dt
        if since < 0.25 then return end
        since = 0
        pcall(update)
    end)
end
