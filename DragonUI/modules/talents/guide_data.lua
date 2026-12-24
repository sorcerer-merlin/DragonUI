-- MediEvil: what the How to Play tab says (guide_page.lua). One table per class, one entry per talent tree, in tree order.
--
-- A row is { spell = rank 1's ID, text = one line on when to use it }, in the order you use them, plus:
--   level  = the level the build gets it, when a talent grants it ({ questing, dungeons } if they differ)
--   talent = the row counts only once this talent (rank 1's spell ID) is learned
--   untilKnown = the spell that replaces this row; the row goes away once you know that one
--   onlyKnown = a talent our builds skip: the row shows only for those who took it
--   chain  = the same thing getting better with levels: only the best one you know is shown

local addon = select(2, ...)

local ARMOR = { spell = 687, chain = { 687, 706, 28176 }, text = "Keep it on at all times." }

local AFFLICTION, DEMONOLOGY, DESTRUCTION = {}, {}, {}

-- Questing ----------------------------------------------------------------------------------------

local IMP = { spell = 688, untilKnown = 697, text = "Your demon until you learn the Voidwalker." }
local VOIDWALKER = { spell = 697, text = "Holds the enemy, so it doesn't hit you." }
local WEAKNESS = { spell = 702, untilKnown = 980, text = "Start with this until you learn Curse of Agony." }
local AGONY = { spell = 980, text = "Start the fight with this." }
local SHARD = { spell = 1120, text = "Below 25% health, when you need a Soul Shard." }

local GROUPS = {
    title = "Several enemies",
    { spell = 5740, text = "Your first way to hit a whole group." },
    { spell = 1949, text = "Hits everything around you, but burns you too." },
    { spell = 27243, text = "Cast it on an enemy in the middle of the group." },
}
local READY = { title = "Before you fight", ARMOR }

local function trouble(first)
    local rows = { title = "When it goes wrong" }
    if first then rows[1] = first end
    rows[#rows + 1] = { spell = 689, text = "You might die." }
    rows[#rows + 1] = { spell = 755, text = "Your demon might die." }
    rows[#rows + 1] = { spell = 1454, text = "Out of mana. Win the health back with Drain Life." }
    rows[#rows + 1] = { spell = 5782, text = "One enemy too many: make it run." }
    return rows
end

local HOLD = "Let your Voidwalker hit the enemy first, and leave its Torment on autocast: that is what keeps the enemy on it. "
    .. "Skip the slow spells on anything that is about to die."

AFFLICTION.questing = {
    note = HOLD,
    { { title = "Your demon", IMP, VOIDWALKER },
      { title = "A normal fight", WEAKNESS, AGONY,
        { spell = 172, text = "Next. You can cast it while moving." },
        { spell = 30108, level = 50, text = "Keep it on enemies that live long enough." },
        { spell = 48181, level = 60, text = "Makes your other curses and plagues hurt more." },
        { spell = 686, text = "Until it dies. Cast it at once when it turns instant." },
        SHARD } },
    { GROUPS, trouble(), READY },
}

DEMONOLOGY.questing = {
    note = HOLD,
    { { title = "Your demon", IMP, VOIDWALKER,
        { spell = 30146, level = 51, text = "Hits very hard. The Voidwalker still holds enemies better." },
        { spell = 47193, level = 40, text = "Makes your demon stronger. Use it often." } },
      { title = "A normal fight", WEAKNESS, AGONY,
        { spell = 172, text = "Next. Works while moving, and sets off Molten Core." },
        { spell = 6353, talent = 47245, level = 48, untilKnown = 29722, text = "When Molten Core lights up. Costs a Soul Shard." },
        { spell = 29722, talent = 47245, level = 64, text = "When Molten Core lights up." },
        { spell = 686, text = "Until it dies." },
        SHARD } },
    { GROUPS, trouble({ spell = 59672, level = 60, text = "A hard fight: turn into a demon yourself." }), READY },
}

DESTRUCTION.questing = {
    note = HOLD,
    { { title = "Your demon", IMP, VOIDWALKER },
      { title = "A normal fight", WEAKNESS, AGONY,
        { spell = 348, text = "Next, standing still. Conflagrate needs it." },
        { spell = 172, text = "Instead of Immolate when you have to move." },
        { spell = 17962, level = 40, text = "Whenever it's ready." },
        { spell = 50796, level = 60, text = "Whenever it's ready." },
        { spell = 686, untilKnown = 29722, text = "Until it dies, or until you learn Incinerate." },
        { spell = 29722, text = "Until it dies." },
        SHARD } },
    { { title = "Several enemies", GROUPS[1], GROUPS[2],
        { spell = 30283, level = 51, text = "Stuns the group for a moment." }, GROUPS[3] },
      trouble(), READY },
}

-- Dungeons ----------------------------------------------------------------------------------------

local TANK = "The tank holds the enemies here, so leave the Voidwalker at home and let the tank go first. "
    .. "Save the slow spells for bosses and the big enemies: small ones die too soon."

local SEED = { spell = 27243, text = "Over and over on four or more enemies. Watch your threat." }
local RAIN = { spell = 5740, untilKnown = 27243, text = "On groups, until you learn Seed of Corruption." }
local FLAME = { spell = 47897, text = "When you're already standing close." }
local DOOM = { spell = 603, text = "On bosses that will live at least another minute." }
local DUNGEON_TROUBLE = {
    title = "When it goes wrong",
    { spell = 29858, text = "Enemies come for you instead of the tank." },
    { spell = 6789, text = "Heals you and sends the enemy running." },
    { spell = 6201, text = "Make one before you start, and use it when you're hurt." },
}
local CURSES = {
    title = "Other curses (one of yours per enemy)",
    { spell = 1490, text = "Helps every caster in the group. One Warlock is enough." },
    { spell = 1714, text = "On casters: their spells take longer." },
    { spell = 18223, onlyKnown = true, text = "Slows an enemy that is running." },
}
local function ready(tap)
    return { title = "Before a boss", ARMOR, { spell = 1454, text = tap } }
end
local TAP = "With its glyph it makes you stronger: keep the buff up."

AFFLICTION.dungeons = {
    note = TANK .. " Every spell you keep on the enemy counts. Don't cast one again until it has almost run out.",
    { { title = "Your demon",
        { spell = 688, untilKnown = 691, text = "Your demon until you learn the Felhunter." },
        { spell = 691, text = "The best one for this spec in a group." } },
      { title = "A long fight",
        { spell = 48181, level = 60, text = "Right after your first Shadow Bolt. Keep it on." },
        { spell = 30108, level = 50, text = "Keep it on." },
        { spell = 172, text = "Once. With Everlasting Affliction, Shadow Bolt renews it." },
        { spell = 980, text = "Keep it on." },
        { spell = 686, text = "Open with it, then cast it whenever the rest is on." },
        { spell = 1120, text = "Instead of Shadow Bolt below 25% health." } } },
    { { title = "Several enemies", RAIN, SEED }, CURSES, DUNGEON_TROUBLE, ready(TAP) },
}

DEMONOLOGY.dungeons = {
    note = TANK .. " Save Metamorphosis for bosses and the biggest groups.",
    { { title = "Your demon",
        { spell = 688, untilKnown = 30146, text = "Your demon until you get the Felguard." },
        { spell = 30146, level = 71, text = "Your demon from now on." },
        { spell = 47193, level = 60, text = "Whenever it's ready." } },
      { title = "A long fight",
        { spell = 348, text = "Keep it on." },
        { spell = 172, text = "Keep it on. It also sets off Molten Core." },
        DOOM,
        { spell = 980, text = "Instead of Doom, when the fight is short." },
        { spell = 29722, talent = 47245, level = 64, text = "When Molten Core lights up." },
        { spell = 6353, talent = 63156, level = 64, text = "Instead of Shadow Bolt below 35% health." },
        { spell = 686, text = "Whenever nothing else is ready." } } },
    { { title = "Several enemies", RAIN,
        { spell = 59672, level = 80, text = "Turn into a demon and use Immolation Aura up close." },
        FLAME, SEED },
      CURSES, DUNGEON_TROUBLE, ready("Before the boss reaches 35%, so you have mana to finish.") },
}

DESTRUCTION.dungeons = {
    note = TANK .. " Conflagrate makes your next spells faster, so follow it with Chaos Bolt and Incinerate.",
    { { title = "Your demon", { spell = 688, text = "Keep it attacking: this spec makes it much stronger." } },
      { title = "A long fight",
        DOOM,
        { spell = 980, text = "Instead of Doom, when the fight is short." },
        { spell = 348, text = "Keep it on." },
        { spell = 17962, level = 59, text = "Whenever it's ready." },
        { spell = 50796, level = 76, text = "Whenever it's ready." },
        { spell = 686, untilKnown = 29722, text = "Whenever nothing else is ready, until Incinerate." },
        { spell = 29722, text = "Whenever nothing else is ready." },
        { spell = 172, text = "Only while you're moving." } } },
    { { title = "Several enemies", RAIN, FLAME, SEED }, CURSES, DUNGEON_TROUBLE, ready(TAP) },
}

AFFLICTION.about = "Curses and plagues that eat the enemy away while you stay out of reach."
DEMONOLOGY.about = "You and your demon fight as a team, and later you turn into one yourself."
DESTRUCTION.about = "Fire and shadow in big, fast hits."

-- Below level 10 ----------------------------------------------------------------------------------
-- No talents yet, so one page for the class, with only what it can have by then.

local FIRST_STEPS = {
    about = "You fight from far away with curses, fire and shadow, and a demon fights beside you.",
    note = "Stand well back, start with your curse, and keep casting until the enemy dies. "
        .. "Eat and drink after a fight to get your health and mana back.",
    { { title = "Your demon",
        { spell = 688, untilKnown = 697, text = "Stands beside you and throws fire." },
        VOIDWALKER },
      { title = "A normal fight", WEAKNESS, AGONY,
        { spell = 348, text = "Next, standing still." },
        { spell = 172, text = "Next. You can cast it while moving." },
        { spell = 686, text = "Until it dies." },
        { spell = 1120, text = "Below 25% health. A Voidwalker costs one Soul Shard." } } },
    { { title = "When it goes wrong",
        { spell = 5782, text = "One enemy too many: make it run." },
        { spell = 1454, text = "Out of mana: turns some of your health into mana." } },
      READY },
}

addon.TalentModule.ns.GUIDES = {
    WARLOCK = { AFFLICTION, DEMONOLOGY, DESTRUCTION, firstSteps = FIRST_STEPS },
}

-- The level each spell is learned at.
addon.TalentModule.ns.GUIDE_LEVELS = {
    [172] = 4, [348] = 1, [603] = 60, [686] = 1, [687] = 1, [688] = 1, [689] = 14, [691] = 30,
    [697] = 10, [702] = 4, [706] = 20, [755] = 12, [980] = 8, [1120] = 10, [1454] = 6, [1490] = 32, [1714] = 26, [1949] = 30,
    [5740] = 20, [5782] = 8, [6201] = 10, [6353] = 48, [6789] = 42, [17962] = 1, [27243] = 70, [28176] = 62,
    [29722] = 64, [29858] = 66, [30108] = 50, [30146] = 50, [30283] = 50, [47193] = 30, [47897] = 75, [48181] = 60,
    [50796] = 60,
}
