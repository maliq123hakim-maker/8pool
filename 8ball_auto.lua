--[[
    CEPIN - 8-Ball & 9-Ball Pool
    Universal (PC & Mobile / All Executors)
    Physics-Verified Auto Pocket, Tricks & Active Guideline
    UI Library: MainLib (habibrodriguez7-art/MainLib)
]]

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
while not Players.LocalPlayer do
    task.wait(0.1)
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local MarketplaceService = game:GetService("MarketplaceService")
local LocalPlayer = Players.LocalPlayer

-- Clean up previous execution if re-run
local env = (type(getgenv) == "function" and getgenv()) or _G
if env._CEPIN_8BALL and type(env._CEPIN_8BALL.cleanup) == "function" then
    pcall(env._CEPIN_8BALL.cleanup)
end

local session = {
    alive = true,
    connections = {},
    drawObjs = {},
    origGuidelineShow = nil,
}
env._CEPIN_8BALL = session

-- Universal HTTP Get
local function httpGet(url)
    local ok, res = pcall(function()
        return game:HttpGet(url)
    end)
    if ok and type(res) == "string" and #res > 0 then
        return res
    end
    local reqFn = request or http_request or (syn and syn.request) or (http and http.request)
    if type(reqFn) == "function" then
        local rOk, resp = pcall(reqFn, { Url = url, Method = "GET" })
        if rOk and type(resp) == "table" and type(resp.Body) == "string" then
            return resp.Body
        end
    end
    error("Gagal mengunduh library UI (HttpGet/request tidak tersedia di executor ini)")
end

local Library = loadstring(httpGet("https://raw.githubusercontent.com/habibrodriguez7-art/MainLib/refs/heads/main/Main.lua"))()

-- Dynamic Game Title
local gameTitle = "8-Ball Pool"
pcall(function()
    local info = MarketplaceService:GetProductInfo(game.PlaceId)
    if info and info.Name and info.Name ~= "" then
        gameTitle = info.Name
    end
end)

-- Game Modules
local ClientFolder = LocalPlayer:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Config = require(Shared:WaitForChild("Config"))
local Net = require(Shared:WaitForChild("Net"))
local TableBuilder = require(Shared:WaitForChild("TableBuilder"))
local Aim = require(Shared:WaitForChild("Physics"):WaitForChild("Aim"))
local Collision = require(Shared:WaitForChild("Physics"):WaitForChild("Collision"))
local Simulation = require(Shared:WaitForChild("Physics"):WaitForChild("Simulation"))
local TablePhys = require(Shared:WaitForChild("Physics"):WaitForChild("Table"))
local ShotJudge = require(Shared:WaitForChild("Rules"):WaitForChild("ShotJudge"))
local NineBallJudge = require(Shared:WaitForChild("Rules"):WaitForChild("NineBallJudge"))
local CuePlacement = require(Shared:WaitForChild("Rules"):WaitForChild("CuePlacement"))

local HubMod = require(ClientFolder:WaitForChild("Hub"))
local InputMod = require(ClientFolder:WaitForChild("Input"))
local GuidelineMod = require(ClientFolder:WaitForChild("Guideline"))
local MatchTargetsMod = require(ClientFolder:WaitForChild("MatchTargets"))
local UltHudMod = require(ClientFolder:WaitForChild("UltHud"))

-- State
local state = {
    alwaysFullLine = true,
    autoPocket = false,
    autoAbility = true,
    humanAim = true,
    autoBank = true,
    autoKick = true,
    autoCombo = true,
    autoPlace = false, -- Default false: ikuti posisi bola putih yang ditempatkan player saat foul
    fallbackHit = true,
    powerMode = "Auto (Smart)",
    delayMode = "Slow (Human)",
    lastShotKey = nil,
    lastUltKey = nil,
    shootingNow = false,
    placeSeq = 1,
}

local cachedHub, cachedInput, cachedMT, cachedUltHud

local function findTableByMetatable(targetMt)
    if not targetMt then return nil end
    if type(filtergc) == "function" then
        local ok, res = pcall(filtergc, "table", { Metatable = targetMt }, true)
        if ok and type(res) == "table" then
            return res
        end
    end
    if type(getgc) == "function" then
        local getMt = getrawmetatable or debug.getmetatable or getmetatable
        local ok, gcList = pcall(getgc, true)
        if ok and type(gcList) == "table" then
            for _, v in ipairs(gcList) do
                if type(v) == "table" then
                    local okMt, mt = pcall(getMt, v)
                    if okMt and mt == targetMt then
                        return v
                    end
                end
            end
        end
    end
    return nil
end

local function getHub()
    if cachedHub and type(cachedHub.matches) == "table" then
        return cachedHub
    end
    cachedHub = findTableByMetatable(HubMod)
    return cachedHub
end

local function getInput()
    if cachedInput and type(cachedInput.shootListeners) == "table" then
        return cachedInput
    end
    cachedInput = findTableByMetatable(InputMod)
    return cachedInput
end

local function getMatchTargets()
    if cachedMT and type(cachedMT.isHolding) == "function" then
        return cachedMT
    end
    cachedMT = findTableByMetatable(MatchTargetsMod)
    return cachedMT
end

local function getUltHud()
    if cachedUltHud and type(cachedUltHud.press) == "function" then
        return cachedUltHud
    end
    cachedUltHud = findTableByMetatable(UltHudMod)
    return cachedUltHud
end

local function getActiveMatch()
    local hub = getHub()
    if not hub or not hub.mySeat then
        return nil, nil, nil
    end
    local seat = hub.mySeat
    local snap = hub.snapshots and hub.snapshots[seat]
    local match = hub.matches and hub.matches[seat]
    if not snap or not match or not match.state then
        return nil, nil, nil
    end
    return hub, snap, match
end

local ACTIVE_PHASES = {
    Aiming = true,
    Placement = true,
    Intro = true,
}

local function isMyAimTurn(snap, match)
    if not snap then return false end
    if snap.shooter ~= LocalPlayer.UserId then return false end
    if not ACTIVE_PHASES[snap.phase] then return false end
    if match then
        local okBusy, busy = pcall(match.isBusy, match)
        if okBusy and busy then return false end
        local okWait, awaiting = pcall(match.awaitingVerdict, match)
        if okWait and awaiting then return false end
    end
    return true
end

local function isPlayerPlacingCue()
    local mt = getMatchTargets()
    if not mt then return false end
    local okH, holding = pcall(mt.isHolding, mt)
    local okD, dragging = pcall(mt.isDragging, mt)
    return (okH and holding) or (okD and dragging)
end

local function isCuePlacementBlocked()
    local mt = getMatchTargets()
    if not mt or type(mt.isBlocked) ~= "function" then return false end
    local ok, blocked = pcall(mt.isBlocked, mt)
    return ok and blocked
end

-- Wrap Guideline.show directly on module table (works on ALL executors & mobile without hookfunction!)
if GuidelineMod and type(GuidelineMod.show) == "function" then
    local oldShow = GuidelineMod.show
    session.origGuidelineShow = oldShow
    GuidelineMod.show = function(self, trace, invalidTarget, difficulty, fullLines, orange, perks)
        if session.alive and state.alwaysFullLine and trace then
            difficulty = "Classic"
            if fullLines == nil then
                local _, _, match = getActiveMatch()
                if match and match.state then
                    local ok, computed = pcall(Aim.fullLines, match.state, trace)
                    if ok and computed then
                        fullLines = computed
                    end
                end
            end
        end
        return oldShow(self, trace, invalidTarget, difficulty, fullLines, orange, perks)
    end
end

-- Drawing Overlay (safe check for executors without Drawing API)
local hasDrawing = false
if (type(Drawing) == "table" or type(Drawing) == "userdata") and type(Drawing.new) == "function" then
    local okTest, testLine = pcall(Drawing.new, "Line")
    if okTest and testLine then
        hasDrawing = true
        pcall(function() testLine:Remove() end)
    end
end
local drawObjs = session.drawObjs

local function makeLine(color, thickness)
    if not hasDrawing then return nil end
    local l = Drawing.new("Line")
    l.Visible = false
    l.Color = color
    l.Thickness = thickness or 2
    l.Transparency = 0.92
    table.insert(drawObjs, l)
    return l
end

local function makeCircle(color, thickness)
    if not hasDrawing then return nil end
    local c = Drawing.new("Circle")
    c.Visible = false
    c.Color = color
    c.Thickness = thickness or 2
    c.NumSides = 28
    c.Filled = false
    c.Transparency = 0.95
    table.insert(drawObjs, c)
    return c
end

local lineCue = makeLine(Color3.fromRGB(255, 255, 255), 2)
local lineObj = makeLine(Color3.fromRGB(0, 255, 140), 2.5)
local lineDeflect = makeLine(Color3.fromRGB(255, 200, 70), 1.6)
local circleGhost = makeCircle(Color3.fromRGB(255, 255, 255), 2)
local circlePocket = makeCircle(Color3.fromRGB(0, 255, 140), 3)

local function hideDrawings()
    for _, obj in ipairs(drawObjs) do
        obj.Visible = false
    end
end

local function toScreen(placement, x, y)
    local cam = Workspace.CurrentCamera
    if not cam or not placement then return nil, false end
    local worldPos = TableBuilder.toWorld(placement, x, y, Config.Guideline.HeightAboveClothInches or 0.05)
    local v, onScreen = cam:WorldToViewportPoint(worldPos)
    if v.Z <= 0 then return nil, false end
    return Vector2.new(v.X, v.Y), onScreen
end

-- Rules & Geometry Helpers
local function isLegalBall(snap, balls, ballId)
    if ballId == 0 then return false end
    if snap.breakShot then return true end
    if snap.game then
        return NineBallJudge.legalTarget(balls, ballId)
    end
    local myGroup = snap.groups and snap.groups[snap.activeTeam]
    return ShotJudge.legalTarget(balls, myGroup, ballId)
end

local function isPathBlocked(balls, x1, y1, ux, uy, maxDist, ignoreIdA, ignoreIdB)
    local r = Config.Balls.RadiusInches
    for _, b in ipairs(balls) do
        if not b.pocketed and b.id ~= 0 and b.id ~= ignoreIdA and b.id ~= ignoreIdB then
            local t = Collision.circleTOI(x1, y1, ux, uy, b.x, b.y, 0, 0, r, maxDist)
            if t and t < maxDist then
                return true
            end
        end
    end
    return false
end

local function findPocketAlongRay(physState, ox, oy, dx, dy, dist)
    if not dist or dist <= 0 then return nil end
    local ex = ox + dx * dist
    local ey = oy + dy * dist
    for _, p in ipairs(physState.geometry.pockets) do
        local d2 = (ex - p.x) ^ 2 + (ey - p.y) ^ 2
        if d2 <= (p.radius + Config.Balls.RadiusInches * 0.75) ^ 2 then
            return p
        end
    end
    return nil
end

-- Exact Physics Simulation Verification (supports spin & elevation!)
local function simulateShot(snap, physState, angle, power, spin, elevation, targetBallId, requiredPocketId, allowAnyLegalPocket)
    local cloned = Simulation.cloneState(physState)
    Simulation.strike(cloned, {
        angle = angle,
        power = power,
        spin = spin or { x = 0, y = 0 },
        elevation = elevation or 0,
    })

    local events = {}
    local dt = Config.Physics.FixedStep or (1 / 120)
    local maxSteps = math.floor(5.5 / dt)

    local firstCueHit = nil
    local cueScratch = false
    local earlyEight = false
    local targetPocketed = false
    local pocketedPocketId = nil
    local anyLegalPocketed = false
    local ninePocketed = false

    local isNineBall = snap.game ~= nil
    local myGroup = snap.groups and snap.groups[snap.activeTeam]
    local eightEligible = (not isNineBall) and ShotJudge.eligible(physState.balls, myGroup)

    local checkedIdx = 0
    for _ = 1, maxSteps do
        if cloned.halted or Simulation.isAtRest(cloned) then
            break
        end
        Simulation.step(cloned, dt, events)

        while checkedIdx < #events do
            checkedIdx = checkedIdx + 1
            local ev = events[checkedIdx]
            if ev.type == "ballHit" then
                if (ev.ball == 0 or ev.other == 0) and firstCueHit == nil then
                    firstCueHit = (ev.ball == 0) and ev.other or ev.ball
                end
            elseif ev.type == "offTable" then
                if ev.ball == 0 then
                    cueScratch = true
                elseif ev.ball == 8 and not isNineBall and not eightEligible then
                    earlyEight = true
                end
            elseif ev.type == "pocket" or ev.type == "removed" then
                if ev.ball == 0 then
                    cueScratch = true
                elseif ev.ball == 8 and not isNineBall then
                    if eightEligible then
                        if requiredPocketId == nil or ev.other == requiredPocketId then
                            targetPocketed = true
                            pocketedPocketId = ev.other
                        else
                            earlyEight = true
                        end
                    else
                        earlyEight = true
                    end
                elseif ev.ball == 9 and isNineBall then
                    ninePocketed = true
                    targetPocketed = true
                    pocketedPocketId = ev.other
                else
                    if ev.ball == targetBallId then
                        targetPocketed = true
                        pocketedPocketId = ev.other
                    end
                    if isLegalBall(snap, physState.balls, ev.ball) then
                        anyLegalPocketed = true
                    end
                end
            end
        end

        if cueScratch or earlyEight then
            return { ok = false, reason = "foul" }
        end
    end

    if firstCueHit == nil then
        return { ok = false, reason = "no_hit" }
    end
    if not isLegalBall(snap, physState.balls, firstCueHit) then
        return { ok = false, reason = "wrong_first_hit" }
    end

    local made
    if isNineBall then
        made = targetPocketed or ninePocketed
    elseif eightEligible then
        made = targetPocketed and (requiredPocketId == nil or pocketedPocketId == requiredPocketId)
    else
        made = targetPocketed or (allowAnyLegalPocket and anyLegalPocketed)
    end

    return {
        ok = made,
        firstCueHit = firstCueHit,
        pocketId = pocketedPocketId,
        cueScratch = cueScratch,
    }
end

local function getConfiguredPower(smartPower)
    if state.powerMode == "Soft (45%)" then return 0.45
    elseif state.powerMode == "Medium (65%)" then return 0.65
    elseif state.powerMode == "Strong (85%)" then return 0.85
    elseif state.powerMode == "Max (100%)" then return 1.0
    end
    return smartPower or 0.65
end

local function getTimingProfile()
    if state.delayMode == "Instant" then
        return { aimMin = 0.08, aimMax = 0.15, pauseMin = 0.12, pauseMax = 0.18 }
    elseif state.delayMode == "Fast" then
        return { aimMin = 0.25, aimMax = 0.45, pauseMin = 0.30, pauseMax = 0.42 }
    elseif state.delayMode == "Legit" then
        return { aimMin = 0.65, aimMax = 1.15, pauseMin = 0.70, pauseMax = 1.05 }
    elseif state.delayMode == "Slow (Human)" then
        return { aimMin = 1.45, aimMax = 2.35, pauseMin = 1.40, pauseMax = 2.20 }
    elseif state.delayMode == "Very Slow (Santai)" then
        return { aimMin = 2.20, aimMax = 3.20, pauseMin = 2.20, pauseMax = 3.40 }
    end
    return { aimMin = 1.45, aimMax = 2.35, pauseMin = 1.40, pauseMax = 2.20 }
end

local function randomRange(a, b)
    return a + math.random() * (b - a)
end

-- Determine which pockets are allowed (respects snap.calledPocket for 8-ball!)
local function getAllowedPockets(snap, physState)
    local isNineBall = snap.game ~= nil
    local myGroup = snap.groups and snap.groups[snap.activeTeam]
    local eightEligible = (not isNineBall) and ShotJudge.eligible(physState.balls, myGroup)

    if eightEligible and snap.calledPocket ~= nil then
        local filtered = {}
        for _, p in ipairs(physState.geometry.pockets) do
            if p.id == snap.calledPocket then
                table.insert(filtered, p)
            end
        end
        if #filtered > 0 then
            return filtered, snap.calledPocket
        end
    end
    return physState.geometry.pockets, nil
end

-- Find optimal cue ball placement when autoPlace is enabled
local function findBestPlacement(snap, physState)
    local r = Config.Balls.RadiusInches
    local pockets = getAllowedPockets(snap, physState)
    local balls = physState.balls
    local bestPlace = nil
    local bestScore = -1e9

    for _, b in ipairs(balls) do
        if not b.pocketed and isLegalBall(snap, balls, b.id) then
            for _, p in ipairs(pockets) do
                local dx = p.x - b.x
                local dy = p.y - b.y
                local distBP = math.sqrt(dx * dx + dy * dy)
                if distBP > 1e-4 then
                    local ux, uy = dx / distBP, dy / distBP
                    if not isPathBlocked(balls, b.x, b.y, ux, uy, distBP, b.id, nil) then
                        for _, backDist in ipairs({ 10, 14, 7, 18 }) do
                            local cx = b.x - ux * (2 * r + backDist)
                            local cy = b.y - uy * (2 * r + backDist)
                            if CuePlacement.valid(physState, cx, cy, snap.breakShot == true) then
                                local score = 100 - distBP * 0.5 - math.abs(backDist - 12)
                                if score > bestScore then
                                    bestScore = score
                                    bestPlace = { x = cx, y = cy, ball = b, pocket = p }
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return bestPlace
end

-- Build & Physics-Verify all candidate shots (Direct + Spin Tricks + Combo + Bank + Kick)
local function findBestShot(snap, physState)
    local cue = Simulation.findBall(physState, 0)
    if not cue or cue.pocketed then return nil end

    local r = Config.Balls.RadiusInches
    local pockets, forcedPocketId = getAllowedPockets(snap, physState)
    local balls = physState.balls
    local geom = physState.geometry
    local isNineBall = snap.game ~= nil

    -- Break shot
    if snap.breakShot then
        local target = nil
        local bestX = -1e9
        for _, b in ipairs(balls) do
            if not b.pocketed and b.id ~= 0 and b.x > bestX then
                bestX = b.x
                target = b
            end
        end
        if target then
            local angle = math.atan2(target.y - cue.y, target.x - cue.x)
            return { angle = angle, power = 0.96, spin = { x = 0, y = 0 }, elevation = 0, ballId = target.id, pocket = nil, isBreak = true }
        end
    end

    local candidates = {}

    local function addCandidate(aimAngle, power, ballId, pocket, score, kind)
        table.insert(candidates, {
            angle = aimAngle,
            power = power,
            ballId = ballId,
            pocket = pocket,
            score = score,
            kind = kind,
        })
    end

    -- 1. Direct Pocket Candidates
    for _, b in ipairs(balls) do
        if not b.pocketed and isLegalBall(snap, balls, b.id) then
            for _, p in ipairs(pockets) do
                local dx = p.x - b.x
                local dy = p.y - b.y
                local distBP = math.sqrt(dx * dx + dy * dy)
                if distBP > 1e-4 then
                    local ux, uy = dx / distBP, dy / distBP
                    local ghostX = b.x - ux * (2 * r)
                    local ghostY = b.y - uy * (2 * r)

                    if TablePhys.containsCenter(geom, ghostX, ghostY, r * 0.15) then
                        local cgx = ghostX - cue.x
                        local cgy = ghostY - cue.y
                        local distCG = math.sqrt(cgx * cgx + cgy * cgy)
                        if distCG > 1e-4 then
                            local cx, cy = cgx / distCG, cgy / distCG
                            local cutDot = cx * ux + cy * uy

                            if cutDot > 0.08 then
                                local aimAngle = math.atan2(cgy, cgx)
                                local tr = Aim.trace(physState, {
                                    angle = aimAngle,
                                    power = 0.7,
                                    spin = { x = 0, y = 0 },
                                    elevation = 0,
                                }, 1, nil)

                                if tr and tr.contact == "ball" and tr.objectId == b.id then
                                    if not isPathBlocked(balls, b.x, b.y, ux, uy, distBP, b.id, nil) then
                                        local score = 200 + (cutDot * 100) - (distBP + distCG) * 0.35
                                        local smartPower = math.clamp(0.42 + (distBP + distCG) * 0.0038 + (1 - cutDot) * 0.18, 0.38, 0.88)
                                        addCandidate(aimAngle, smartPower, b.id, p, score, "direct")
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 2. Combo / Carom Shots (Cue -> Legal Ball A -> Target Ball B -> Pocket)
    if state.autoCombo then
        for _, ballA in ipairs(balls) do
            if not ballA.pocketed and isLegalBall(snap, balls, ballA.id) then
                for _, ballB in ipairs(balls) do
                    if not ballB.pocketed and ballB.id ~= 0 and ballB.id ~= ballA.id then
                        local validB = isNineBall or (ballB.id ~= 8 and isLegalBall(snap, balls, ballB.id))
                        if validB then
                            for _, p in ipairs(pockets) do
                                local dx = p.x - ballB.x
                                local dy = p.y - ballB.y
                                local distBP = math.sqrt(dx * dx + dy * dy)
                                if distBP > 1e-4 then
                                    local ux, uy = dx / distBP, dy / distBP
                                    local ghostBX = ballB.x - ux * (2 * r)
                                    local ghostBY = ballB.y - uy * (2 * r)

                                    local abx = ghostBX - ballA.x
                                    local aby = ghostBY - ballA.y
                                    local distAB = math.sqrt(abx * abx + aby * aby)
                                    if distAB > 1e-4 and distAB < 38 then
                                        local abux, abuy = abx / distAB, aby / distAB
                                        if (abux * ux + abuy * uy) > 0.22 then
                                            local ghostAX = ballA.x - abux * (2 * r)
                                            local ghostAY = ballA.y - abuy * (2 * r)
                                            if TablePhys.containsCenter(geom, ghostAX, ghostAY, r * 0.1) then
                                                local cgx = ghostAX - cue.x
                                                local cgy = ghostAY - cue.y
                                                local distCG = math.sqrt(cgx * cgx + cgy * cgy)
                                                if distCG > 1e-4 then
                                                    local cx, cy = cgx / distCG, cgy / distCG
                                                    local cutDot = cx * abux + cy * abuy
                                                    if cutDot > 0.22 then
                                                        local aimAngle = math.atan2(cgy, cgx)
                                                        local tr = Aim.trace(physState, {
                                                            angle = aimAngle,
                                                            power = 0.78,
                                                            spin = { x = 0, y = 0 },
                                                            elevation = 0,
                                                        }, 1, nil)
                                                        if tr and tr.contact == "ball" and tr.objectId == ballA.id then
                                                            local bonus = (isNineBall and ballB.id == 9) and 60 or 0
                                                            addCandidate(aimAngle, 0.76, ballB.id, p, 110 + bonus + cutDot * 40 - distAB * 0.5, "combo")
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 3. 1-Rail Bank Shots (Cue -> Legal Ball -> Cushion -> Pocket)
    local halfL = geom.halfLength - r
    local halfW = geom.halfWidth - r
    local mirrors = {
        function(px, py) return px, 2 * halfW - py end,
        function(px, py) return px, -2 * halfW - py end,
        function(px, py) return 2 * halfL - px, py end,
        function(px, py) return -2 * halfL - px, py end,
    }

    if state.autoBank then
        for _, b in ipairs(balls) do
            if not b.pocketed and isLegalBall(snap, balls, b.id) then
                for _, p in ipairs(pockets) do
                    for _, mirrorFn in ipairs(mirrors) do
                        local mx, my = mirrorFn(p.x, p.y)
                        local dx = mx - b.x
                        local dy = my - b.y
                        local distBM = math.sqrt(dx * dx + dy * dy)
                        if distBM > 1e-4 then
                            local ux, uy = dx / distBM, dy / distBM
                            local ghostX = b.x - ux * (2 * r)
                            local ghostY = b.y - uy * (2 * r)
                            if TablePhys.containsCenter(geom, ghostX, ghostY, r * 0.1) then
                                local cgx = ghostX - cue.x
                                local cgy = ghostY - cue.y
                                local distCG = math.sqrt(cgx * cgx + cgy * cgy)
                                if distCG > 1e-4 then
                                    local cx, cy = cgx / distCG, cgy / distCG
                                    local cutDot = cx * ux + cy * uy
                                    if cutDot > 0.30 then
                                        local aimAngle = math.atan2(cgy, cgx)
                                        local tr = Aim.trace(physState, {
                                            angle = aimAngle,
                                            power = 0.82,
                                            spin = { x = 0, y = 0 },
                                            elevation = 0,
                                        }, 1, nil)
                                        if tr and tr.contact == "ball" and tr.objectId == b.id then
                                            addCandidate(aimAngle, 0.82, b.id, p, 80 + (cutDot * 50) - (distBM + distCG) * 0.35, "bank")
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 4. 1-Rail Kick Shots (when snookered: Cue -> Cushion -> Legal Ball -> Pocket)
    if state.autoKick then
        for _, b in ipairs(balls) do
            if not b.pocketed and isLegalBall(snap, balls, b.id) then
                for _, p in ipairs(pockets) do
                    local dx = p.x - b.x
                    local dy = p.y - b.y
                    local distBP = math.sqrt(dx * dx + dy * dy)
                    if distBP > 1e-4 then
                        local ux, uy = dx / distBP, dy / distBP
                        local ghostX = b.x - ux * (2 * r)
                        local ghostY = b.y - uy * (2 * r)
                        if TablePhys.containsCenter(geom, ghostX, ghostY, r * 0.1) then
                            for _, mirrorFn in ipairs(mirrors) do
                                local mgx, mgy = mirrorFn(ghostX, ghostY)
                                local aimAngle = math.atan2(mgy - cue.y, mgx - cue.x)
                                local tr = Aim.trace(physState, {
                                    angle = aimAngle,
                                    power = 0.78,
                                    spin = { x = 0, y = 0 },
                                    elevation = 0,
                                }, 1, nil)
                                if tr and tr.contact == "rail" then
                                    addCandidate(aimAngle, 0.78, b.id, p, 40 - distBP * 0.3, "kick")
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(candidates, function(a, b) return a.score > b.score end)

    -- Cue ball contact points (spin tricks): center, topspin/follow, backspin/draw, left/right english
    local spinTricks = {
        { x = 0, y = 0 },
        { x = 0, y = 0.55 },
        { x = 0, y = -0.55 },
        { x = -0.5, y = 0 },
        { x = 0.5, y = 0 },
    }

    -- Verify top candidates with exact Simulation engine (micro-angles + spin tricks + power variations)
    local maxVerify = math.min(#candidates, 12)
    local simCount = 0
    for i = 1, maxVerify do
        local cand = candidates[i]
        local basePower = math.clamp(getConfiguredPower(cand.power), Config.Input.MinPowerToShoot or 0.04, 1)
        local reqPocket = forcedPocketId or (cand.pocket and cand.pocket.id)
        local offsets = (cand.kind == "direct") and { 0, -0.8, 0.8, -1.7, 1.7, -2.8, 2.8 } or { 0, -1.0, 1.0 }

        -- First pass: fast center-ball angle sweep
        for _, offsetDeg in ipairs(offsets) do
            local testAngle = cand.angle + math.rad(offsetDeg)
            local simRes = simulateShot(snap, physState, testAngle, basePower, { x = 0, y = 0 }, 0, cand.ballId, reqPocket, cand.kind ~= "direct")
            simCount = simCount + 1
            if simCount % 3 == 0 then task.wait() end
            if simRes.ok then
                cand.angle = testAngle
                cand.power = basePower
                cand.spin = { x = 0, y = 0 }
                cand.elevation = 0
                return cand
            end
        end

        -- Second pass (only for top 4 candidates): try spin tricks (follow/draw/english) & harder/softer power
        if i <= 4 then
            for _, sp in ipairs(spinTricks) do
                for _, pwr in ipairs({ basePower, math.clamp(basePower + 0.18, 0.4, 0.95), math.clamp(basePower - 0.16, 0.35, 0.85) }) do
                    local simRes = simulateShot(snap, physState, cand.angle, pwr, sp, 0, cand.ballId, reqPocket, cand.kind ~= "direct")
                    simCount = simCount + 1
                    if simCount % 3 == 0 then task.wait() end
                    if simRes.ok then
                        cand.power = pwr
                        cand.spin = sp
                        cand.elevation = 0
                        return cand
                    end
                end
            end
        end
    end

    -- Fallback 1: Direct legal hit without fouling
    if state.fallbackHit then
        for _, b in ipairs(balls) do
            if not b.pocketed and isLegalBall(snap, balls, b.id) then
                local aimAngle = math.atan2(b.y - cue.y, b.x - cue.x)
                local tr = Aim.trace(physState, {
                    angle = aimAngle,
                    power = 0.52,
                    spin = { x = 0, y = 0 },
                    elevation = 0,
                }, 1, nil)
                if tr and tr.contact == "ball" and tr.objectId == b.id then
                    local simRes = simulateShot(snap, physState, aimAngle, 0.52, { x = 0, y = 0 }, 0, b.id, forcedPocketId, true)
                    if simRes.firstCueHit and isLegalBall(snap, balls, simRes.firstCueHit) and not simRes.cueScratch then
                        return { angle = aimAngle, power = 0.52, spin = { x = 0, y = 0 }, elevation = 0, ballId = b.id, pocket = nil, isFallback = true }
                    end
                end
            end
        end

        -- Fallback 2: 1-Rail Kick just to touch a legal ball when completely snookered
        for _, b in ipairs(balls) do
            if not b.pocketed and isLegalBall(snap, balls, b.id) then
                for _, mirrorFn in ipairs(mirrors) do
                    local mx, my = mirrorFn(b.x, b.y)
                    local aimAngle = math.atan2(my - cue.y, mx - cue.x)
                    local simRes = simulateShot(snap, physState, aimAngle, 0.68, { x = 0, y = 0 }, 0, b.id, forcedPocketId, true)
                    if simRes.firstCueHit and isLegalBall(snap, balls, simRes.firstCueHit) and not simRes.cueScratch then
                        return { angle = aimAngle, power = 0.68, spin = { x = 0, y = 0 }, elevation = 0, ballId = b.id, pocket = nil, isFallback = true }
                    end
                end
            end
        end
    end

    return nil
end

-- Human-like smooth angle rotation
local function shortestAngleDiff(fromAngle, toAngle)
    local diff = (toAngle - fromAngle) % (2 * math.pi)
    if diff > math.pi then
        diff = diff - 2 * math.pi
    end
    return diff
end

local function smoothAimTo(hub, snap, match, input, targetAngle)
    if not input then return end
    local startAngle = input.angle or 0
    local diff = shortestAngleDiff(startAngle, targetAngle)

    if not state.humanAim or math.abs(diff) < 0.008 then
        if type(input.setAngle) == "function" then
            input:setAngle(targetAngle)
        else
            input.angle = targetAngle
        end
        pcall(function() hub:reportAim(snap.id, targetAngle, 0, 0) end)
        return
    end

    local timing = getTimingProfile()
    local dur = randomRange(timing.aimMin, timing.aimMax)
    local t0 = os.clock()
    local lastReport = 0

    while true do
        if isPlayerPlacingCue() then
            return
        end

        local elapsed = os.clock() - t0
        local alpha = math.clamp(elapsed / dur, 0, 1)
        local ease = alpha < 0.5 and (4 * alpha * alpha * alpha) or (1 - ((-2 * alpha + 2) ^ 3) / 2)
        local curAngle = startAngle + diff * ease

        if type(input.setAngle) == "function" then
            input:setAngle(curAngle)
        else
            input.angle = curAngle
        end

        if os.clock() - lastReport >= 0.065 then
            lastReport = os.clock()
            pcall(function() hub:reportAim(snap.id, curAngle, 0, 0) end)
        end

        if alpha >= 1 then break end
        RunService.RenderStepped:Wait()

        local curSnap = hub.snapshots and hub.snapshots[hub.mySeat]
        if not isMyAimTurn(curSnap, match) then return end
    end
end

local function executeShot(hub, snap, match, shot)
    local input = getInput()
    if not shot or not hub or not snap or not match then return end

    -- Call pocket ONLY if 8-ball eligible AND player hasn't already chosen a pocket
    if not snap.game and not snap.breakShot then
        local myGroup = snap.groups and snap.groups[snap.activeTeam]
        if ShotJudge.eligible(match.state.balls, myGroup) and shot.pocket then
            if snap.calledPocket == nil then
                pcall(function()
                    hub:action("Pocket", { pocket = shot.pocket.id })
                end)
                task.wait(0.35)
                snap = hub.snapshots[hub.mySeat]
                if not isMyAimTurn(snap, match) then return end
            end
        end
    end

    -- Apply winning spin contact point on cue ball
    local sp = shot.spin or { x = 0, y = 0 }
    if input then
        input.spinX = sp.x
        input.spinY = sp.y
    end

    -- Smooth human-like aim
    smoothAimTo(hub, snap, match, input, shot.angle)
    if isPlayerPlacingCue() then return end

    -- Natural human pause before striking
    local timing = getTimingProfile()
    task.wait(randomRange(timing.pauseMin, timing.pauseMax))

    -- Re-verify turn & cue placement before firing
    if isPlayerPlacingCue() or isCuePlacementBlocked() then return end
    local curSnap = hub.snapshots and hub.snapshots[hub.mySeat]
    if not isMyAimTurn(curSnap, match) then return end

    local power = math.clamp(getConfiguredPower(shot.power), Config.Input.MinPowerToShoot or 0.04, 1)

    if input and type(input.shootListeners) == "table" and #input.shootListeners > 0 then
        for _, fn in ipairs(input.shootListeners) do
            pcall(fn, power, power)
        end
    else
        pcall(function()
            hub:fire(curSnap.id, shot.angle, power, sp, shot.elevation or 0, 0, 0)
        end)
    end
end

-- Auto Ability Activation
local function tryAutoActivateAbility(snap)
    if not state.autoAbility or not snap then return end
    if snap.shooter ~= LocalPlayer.UserId then return end
    local ultHud = getUltHud()
    if ultHud and ultHud.bound then
        local ults = snap.ults
        local armed = type(ults) == "table" and ults.armed
        if not armed then
            local ultKey = tostring(snap.id) .. ":" .. tostring(snap.epoch) .. ":" .. tostring(snap.turnId)
            if state.lastUltKey ~= ultKey then
                state.lastUltKey = ultKey
                pcall(function()
                    if type(ultHud.press) == "function" then
                        ultHud:press()
                    else
                        Net.get("UltActivate"):FireServer()
                    end
                end)
                task.wait(0.2)
            end
        end
    end
end

-- RenderStepped: Active Full Guideline + Pocket Entry Highlight
table.insert(session.connections, RunService.RenderStepped:Connect(function()
    if not session.alive then return end
    if not hasDrawing or not state.alwaysFullLine then
        hideDrawings()
        return
    end

    local hub, snap, match = getActiveMatch()
    local input = getInput()
    if not hub or not snap or not match or not input or not isMyAimTurn(snap, match) then
        hideDrawings()
        return
    end

    local physState = match.state
    local placement = match.placement
    local cue = Simulation.findBall(physState, 0)
    if not cue or cue.pocketed or not placement then
        hideDrawings()
        return
    end

    local spin = (type(input.getSpin) == "function" and input:getSpin()) or { x = 0, y = 0 }
    local elev = (type(input.getElevation) == "function" and input:getElevation()) or 0

    local tr = Aim.trace(physState, {
        angle = input.angle or 0,
        power = 0.7,
        spin = spin,
        elevation = elev,
    }, 1, nil)

    if not tr or tr.contact == "none" then
        hideDrawings()
        return
    end

    local pStart, ok1 = toScreen(placement, tr.startX, tr.startY)
    local pGhost, ok2 = toScreen(placement, tr.ghostX, tr.ghostY)
    if not pStart or not pGhost or (not ok1 and not ok2) then
        hideDrawings()
        return
    end

    local isLegal = true
    if tr.contact == "ball" and tr.objectId and not snap.breakShot then
        isLegal = isLegalBall(snap, physState.balls, tr.objectId)
    end
    local mainColor = isLegal and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(255, 75, 75)

    lineCue.From = pStart
    lineCue.To = pGhost
    lineCue.Color = mainColor
    lineCue.Visible = true

    local edgePoint = toScreen(placement, tr.ghostX + Config.Balls.RadiusInches, tr.ghostY)
    local radPx = edgePoint and math.clamp((edgePoint - pGhost).Magnitude, 6, 40) or 12
    circleGhost.Position = pGhost
    circleGhost.Radius = radPx
    circleGhost.Color = mainColor
    circleGhost.Visible = true

    local full = Aim.fullLines(physState, tr)
    local pocketHit = nil

    if tr.contact == "ball" and tr.objectId and full and full.object then
        local objBall = Simulation.findBall(physState, tr.objectId)
        if objBall then
            pocketHit = findPocketAlongRay(physState, objBall.x, objBall.y, tr.objectDirX, tr.objectDirY, full.object)
            local pObjA = toScreen(placement, objBall.x, objBall.y)
            local pObjB = toScreen(placement, objBall.x + tr.objectDirX * full.object, objBall.y + tr.objectDirY * full.object)
            if pObjA and pObjB then
                lineObj.From = pObjA
                lineObj.To = pObjB
                if not isLegal then
                    lineObj.Color = Color3.fromRGB(255, 75, 75)
                elseif pocketHit then
                    lineObj.Color = Color3.fromRGB(0, 255, 120)
                else
                    lineObj.Color = Color3.fromRGB(90, 200, 255)
                end
                lineObj.Visible = true
            else
                lineObj.Visible = false
            end
        else
            lineObj.Visible = false
        end
    else
        lineObj.Visible = false
    end

    if pocketHit and isLegal then
        local pPocket = toScreen(placement, pocketHit.x, pocketHit.y)
        if pPocket then
            circlePocket.Position = pPocket
            circlePocket.Radius = radPx * 1.45
            circlePocket.Color = Color3.fromRGB(0, 255, 120)
            circlePocket.Visible = true
        else
            circlePocket.Visible = false
        end
    else
        circlePocket.Visible = false
    end

    if full and full.cue and (tr.cueDirX ~= 0 or tr.cueDirY ~= 0) then
        local pDefB = toScreen(placement, tr.ghostX + tr.cueDirX * full.cue, tr.ghostY + tr.cueDirY * full.cue)
        if pDefB then
            lineDeflect.From = pGhost
            lineDeflect.To = pDefB
            lineDeflect.Visible = true
        else
            lineDeflect.Visible = false
        end
    else
        lineDeflect.Visible = false
    end
end)

-- Auto Pocket & Auto Ability Loop
local lastCuePos = nil
local lastCueMoveAt = 0

task.spawn(function()
    while session.alive do
        task.wait(0.25)
        if not state.shootingNow then
            local hub, snap, match = getActiveMatch()
            if hub and snap and match and isMyAimTurn(snap, match) then
                -- Auto-activate ability as soon as it's ready
                if state.autoAbility then
                    tryAutoActivateAbility(snap)
                end

                if state.autoPocket then
                    -- Wait while player is dragging/placing cue ball or if cue ball is in an invalid spot
                    if isPlayerPlacingCue() or isCuePlacementBlocked() then
                        lastCueMoveAt = os.clock()
                        continue
                    end

                    local cue = Simulation.findBall(match.state, 0)
                    if cue then
                        local curPos = Vector2.new(cue.x, cue.y)
                        if lastCuePos and (curPos - lastCuePos).Magnitude > 0.05 then
                            lastCuePos = curPos
                            lastCueMoveAt = os.clock()
                            continue
                        end
                        lastCuePos = curPos
                    end

                    -- Give player 0.6s settle time after moving ball-in-hand
                    if (snap.ballInHand or snap.phase == "Placement") and not state.autoPlace and (os.clock() - lastCueMoveAt) < 0.6 then
                        continue
                    end

                    local turnKey = tostring(snap.id) .. ":" .. tostring(snap.epoch) .. ":" .. tostring(snap.turnId)
                    if state.lastShotKey ~= turnKey then
                        state.shootingNow = true
                        local ok, err = pcall(function()
                            if state.autoPlace and (snap.ballInHand or snap.phase == "Placement") and not snap.breakShot then
                                local place = findBestPlacement(snap, match.state)
                                if place then
                                    state.placeSeq = state.placeSeq + 1
                                    CuePlacement.set(match.state, 0, place.x, place.y)
                                    hub:action("Place", { x = place.x, y = place.y, seq = state.placeSeq })
                                    task.wait(0.45)
                                end
                            end

                            local shot = findBestShot(snap, match.state)
                            if shot then
                                state.lastShotKey = turnKey
                                executeShot(hub, snap, match, shot)
                            end
                        end)
                        if not ok then
                            warn("[CEPIN Auto] error:", err)
                        end
                        state.shootingNow = false
                    end
                end
            else
                lastCuePos = nil
            end
        end
    end
end)

-- Register cleanup for safe re-execution across all executors/devices
session.cleanup = function()
    session.alive = false
    for _, conn in ipairs(session.connections) do
        pcall(function() conn:Disconnect() end)
    end
    for _, obj in ipairs(session.drawObjs) do
        pcall(function()
            obj.Visible = false
            obj:Remove()
        end)
    end
    if GuidelineMod and session.origGuidelineShow then
        GuidelineMod.show = session.origGuidelineShow
    end
    pcall(function() Library:Cleanup() end)
end

-- Build UI using MainLib
local Window = Library:Window({
    Title = "CEPIN",
    Footer = gameTitle .. " • by Cepinn",
})

local MainTab = Window:AddTab({
    Name = "Main",
    Icon = "crosshair",
})

local LineSection = MainTab:AddSection("Guideline", true)

LineSection:AddToggle({
    Title = "Always Full Line",
    Default = true,
    Callback = function(val)
        state.alwaysFullLine = val
        if not val then
            hideDrawings()
        end
    end,
})

local AutoSection = MainTab:AddSection("Auto Pocket", true)

AutoSection:AddToggle({
    Title = "Auto Pocket",
    Default = false,
    Callback = function(val)
        state.autoPocket = val
        if val then
            state.lastShotKey = nil
        end
    end,
})

AutoSection:AddToggle({
    Title = "Auto Ability",
    Default = true,
    Callback = function(val)
        state.autoAbility = val
    end,
})

AutoSection:AddToggle({
    Title = "Auto Place Ball-in-Hand",
    Default = false,
    Callback = function(val)
        state.autoPlace = val
    end,
})

AutoSection:AddDropdown({
    Title = "Speed",
    Options = { "Slow (Human)", "Very Slow (Santai)", "Legit", "Fast", "Instant" },
    Default = "Slow (Human)",
    Callback = function(val)
        state.delayMode = val
    end,
})

AutoSection:AddButton({
    Title = "Shoot Once",
    Callback = function()
        if state.shootingNow then return end
        local hub, snap, match = getActiveMatch()
        if not hub or not snap or not match or not isMyAimTurn(snap, match) then
            Library:MakeNotify({
                Title = "CEPIN",
                Description = "Bukan giliran kamu atau belum di meja!",
                Time = 3,
            })
            return
        end
        state.shootingNow = true
        task.spawn(function()
            local ok, err = pcall(function()
                local shot = findBestShot(snap, match.state)
                if not shot then
                    Library:MakeNotify({
                        Title = "CEPIN",
                        Description = "Tidak ada bola yang bisa dimasukkan!",
                        Time = 3,
                    })
                    return
                end
                executeShot(hub, snap, match, shot)
            end)
            if not ok then warn("[CEPIN Auto]", err) end
            state.shootingNow = false
        end)
    end,
})
