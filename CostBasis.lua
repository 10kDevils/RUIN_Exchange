-- RUIN Exchange: what you paid. Every item you buy (from a merchant, or a
-- buyout on the auction house) goes into its average cost per item, the way
-- a stock's cost basis works: each purchase is weighted by how many you
-- bought, and using, selling or giving some away lowers how many you hold but
-- not what each cost. Sell or use them all and the next purchase starts a
-- fresh average. Drops and quest rewards cost nothing and don't count.
-- The tooltip shows it as "You paid".
local ADDON, ns = ...
local R = RUIN_API
if not R then return end

local CB = {}
ns.Cost = CB
local M, db

CB.CONFIRM = 3          -- seconds a purchase waits for the money to leave your bags

local function costs() db.costs = db.costs or {}; return db.costs end

-- how many you have: bags, the reagent bag and the bank
local function have(id)
    if not GetItemCount then return 0 end
    local ok, n = pcall(GetItemCount, id, true, false, true)
    return (ok and tonumber(n)) or tonumber(GetItemCount(id, true)) or 0
end

-- A purchase: qty items for total copper.
function CB.Record(id, qty, total)
    id, qty, total = tonumber(id), tonumber(qty), tonumber(total)
    if not (id and qty and qty > 0 and total and total >= 0) then return end
    local c = costs()[id]
    if not c or (c.h or 0) <= 0 then c = { a = 0, h = 0, n = c and c.n or 0 } end    -- a fresh position
    local held = c.h + qty
    c.a = (c.a * c.h + total) / held
    c.h, c.n, c.t = held, (c.n or 0) + qty, time and time() or 0
    c.seen = have(id)
    costs()[id] = c
    return c
end

-- What you paid for one: the average, how many of those you still hold, and how many you've bought.
function CB.Get(id)
    local c = db and costs()[tonumber(id) or 0]
    if not c or not c.a then return nil end
    return math.floor(c.a + 0.5), c.h or 0, c.n or 0
end

-- Fewer than last time: some were used, sold or given away. More (a drop, the
-- mail bringing a purchase) changes nothing.
function CB.Sync()
    for id, c in pairs(costs()) do
        if (c.h or 0) > 0 then
            local now = have(id)
            if c.seen and now < c.seen then c.h = math.max(0, c.h - (c.seen - now)) end
            c.seen = now
        end
    end
end

---------------------------------------------------------------------------
-- Purchases, counted once the money has actually left your bags (a buy that
-- fails, bags full or too little gold, costs nothing and isn't counted)
---------------------------------------------------------------------------
local pending = {}
local lastMoney

function CB.Pending(id, qty, total)
    if not (id and qty and total and total > 0) then return end
    pending[#pending + 1] = { id = id, qty = qty, total = total, at = GetTime() }
end

local function onMoney()
    local now = GetMoney and GetMoney() or 0
    local spent = lastMoney and (lastMoney - now) or 0
    lastMoney = now
    if spent <= 0 then return end
    local t = GetTime()
    for i = #pending, 1, -1 do if t - pending[i].at > CB.CONFIRM then table.remove(pending, i) end end
    -- the purchase whose price this is (a merchant's rounding allowed)
    for i, p in ipairs(pending) do
        if math.abs(p.total - spent) <= math.max(1, p.qty) then
            table.remove(pending, i)
            CB.Record(p.id, p.qty, spent)
            return
        end
    end
end

local function itemID(link) return link and tonumber(tostring(link):match("item:(%d+)")) end

-- a merchant
local function onBuyMerchant(index, qty)
    if not GetMerchantItemInfo then return end
    local _, _, price, stack, _, _, extended = GetMerchantItemInfo(index)
    price, stack = tonumber(price) or 0, math.max(1, tonumber(stack) or 1)
    if price <= 0 then return end                       -- paid in tokens, not gold
    local id = (GetMerchantItemID and GetMerchantItemID(index)) or itemID(GetMerchantItemLink and GetMerchantItemLink(index))
    if not id then return end
    qty = tonumber(qty) or stack
    CB.Pending(id, qty, math.floor(price / stack * qty + 0.5))
end

-- the auction house: commodities (stacks bought by the number) ...
local commodity
local function onStartCommodity(id, qty) commodity = { id = tonumber(id), qty = tonumber(qty) } end
local function onCommodityPrice(unit, total)
    if commodity then commodity.total = tonumber(total) or (tonumber(unit) or 0) * (commodity.qty or 0) end
end
local function onConfirmCommodity(id, qty)
    local c = commodity
    if c and c.total and (not id or tonumber(id) == c.id) then CB.Pending(c.id, tonumber(qty) or c.qty, c.total) end
end
-- ... and single auctions, bought out
local function onPlaceBid(auctionID, bid)
    local AH = rawget(_G, "C_AuctionHouse")
    local info = AH and AH.GetAuctionInfoByID and AH.GetAuctionInfoByID(auctionID)
    if type(info) ~= "table" then return end
    local buyout = tonumber(info.buyoutAmount)
    if not buyout or tonumber(bid) < buyout then return end      -- a bid that can still be outbid isn't a purchase yet
    local id = info.itemKey and info.itemKey.itemID or itemID(info.itemLink)
    CB.Pending(id, tonumber(info.quantity) or 1, tonumber(bid))
end
-- the older auction house
local function onPlaceAuctionBid(kind, index, bid)
    if not GetAuctionItemInfo then return end
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = GetAuctionItemInfo(kind, index)
    buyout = tonumber(buyout)
    if not buyout or buyout <= 0 or tonumber(bid) < buyout then return end
    id = tonumber(id) or itemID(GetAuctionItemLink and GetAuctionItemLink(kind, index))
    CB.Pending(id, tonumber(count) or 1, tonumber(bid))
end

CB.hooks = { merchant = onBuyMerchant, startCommodity = onStartCommodity, commodityPrice = onCommodityPrice,
    confirmCommodity = onConfirmCommodity, bid = onPlaceBid, oldBid = onPlaceAuctionBid }

function CB.Init(module, savedDb)
    M, db = module, savedDb
    costs()
    lastMoney = GetMoney and GetMoney() or 0
    if hooksecurefunc then
        if type(rawget(_G, "BuyMerchantItem")) == "function" then hooksecurefunc("BuyMerchantItem", onBuyMerchant) end
        if type(rawget(_G, "PlaceAuctionBid")) == "function" then hooksecurefunc("PlaceAuctionBid", onPlaceAuctionBid) end
        local AH = rawget(_G, "C_AuctionHouse")
        if type(AH) == "table" then
            for fn, h in pairs({ StartCommoditiesPurchase = onStartCommodity, ConfirmCommoditiesPurchase = onConfirmCommodity, PlaceBid = onPlaceBid }) do
                if type(AH[fn]) == "function" then pcall(hooksecurefunc, AH, fn, h) end
            end
        end
    end
    local ev = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_MONEY", "COMMODITY_PRICE_UPDATED", "BAG_UPDATE_DELAYED", "PLAYER_ENTERING_WORLD" }) do pcall(ev.RegisterEvent, ev, e) end
    local syncing = false
    ev:SetScript("OnEvent", function(_, event, a, b)
        if event == "PLAYER_MONEY" then onMoney()
        elseif event == "COMMODITY_PRICE_UPDATED" then onCommodityPrice(a, b)
        elseif event == "PLAYER_ENTERING_WORLD" then lastMoney = GetMoney and GetMoney() or lastMoney
        elseif event == "BAG_UPDATE_DELAYED" and not syncing then
            syncing = true
            C_Timer.After(0.5, function() syncing = false; pcall(CB.Sync) end)
        end
    end)
    M.Cost = CB
end
