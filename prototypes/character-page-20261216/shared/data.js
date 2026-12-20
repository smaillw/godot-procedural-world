/* 角色页原型 · 共享数据层（A / B 共用）
 * 真值：character_page.gd / tools.gd / bag_filter.gd / creature.gd
 * 等级、经验、法力三样游戏里没有 → 布局里只画灰条 +「占位」。 */
window.PROTO = (function () {
  "use strict";
  const SLOT_NAMES = { head:"头", shoulders:"肩", body:"胸", arms:"臂", belt:"腰", legs:"腿", feet:"脚", bag:"背包" };
  const ARMOR_ORDER = ["head","shoulders","body","arms","belt","legs","feet"];
  const BELT_ORDER = ["head","shoulders","body","arms","belt","legs","feet","bag"];
  const CYCLE_ORDER = ["stone_axe","iron_axe","stone_pickaxe","iron_pickaxe","obsidian_pickaxe",
                       "spear","iron_spear","obsidian_spear","torch"];
  const HOTKEY = { stone_axe:"2", iron_axe:"2", spear:"3", iron_spear:"3", obsidian_spear:"3",
                   torch:"4", stone_pickaxe:"5", iron_pickaxe:"5", obsidian_pickaxe:"5" };
  const TIER_COLOR = { straw:"var(--armor-straw)", hide:"var(--armor-hide)",
                       iron:"var(--armor-iron)", obsidian:"var(--armor-obsidian)" };
  const TIER_NAME = { straw:"草编", hide:"兽皮", iron:"铁鳞", obsidian:"黑曜石" };
  const TIER_ORDER = ["straw","hide","iron","obsidian"];
  const ARMOR_K = 12.0;
  const ARMOR_SET_BONUS = { straw:.5, hide:1, iron:1.5, obsidian:2 };
  const BASE_BAG_CAPACITY = 20;
  const STAT_MAX = 100;
  const WARMTH_MIN = 22, WARMTH_MAX = 43, WARMTH_WARN_LO = 34, WARMTH_WARN_HI = 39.5;
  const BAG_CATS = [ {id:"all",name:"全部"}, {id:"equip",name:"装备"},
                     {id:"material",name:"材料"}, {id:"prop",name:"道具"} ];
  const BAG_CAP_MAX = 45;
  const EXTRA_EQUIP = ["backpack","big_backpack"];
  const FORCE_PROP = ["heat_stone"];
  const CAT_NAME = { tool:"工具", armor:"护甲", material:"材料", food:"食物", container:"容器" };

  /* creature.gd SPEC.hp —— 真实口径 */
  const CREATURES = {
    deer: { name:"鹿", hp:20, dmg:0 },
    boar: { name:"野猪", hp:45, dmg:14 },
    wolf: { name:"狼", hp:30, dmg:9 },
  };

  const ITEMS = {
    stone_axe:{name:"石斧",cat:"tool",dmg:3,chop:2.4,use:"装备后砍树；伤害 3.0，砍树倍率 2.4。"},
    iron_axe:{name:"铁斧",cat:"tool",dmg:4.5,chop:3.6,use:"装备后砍树；伤害 4.5，砍树倍率 3.6。"},
    stone_pickaxe:{name:"石镐",cat:"tool",dmg:2.5,mine:1,chop:1,use:"拿在手上才能开采铁矿/煤矿；伤害 2.5，采矿速度 1.0×。"},
    iron_pickaxe:{name:"铁镐",cat:"tool",dmg:3.5,mine:1.5,chop:1,use:"拿在手上开采铁矿/煤矿；伤害 3.5，采矿速度 1.5×。"},
    obsidian_pickaxe:{name:"黑曜石镐",cat:"tool",dmg:4.5,mine:2,chop:1,use:"拿在手上开采铁矿/煤矿/黑曜石；伤害 4.5，采矿速度 2.0×。"},
    torch:{name:"火把",cat:"tool",dmg:1,chop:1,use:"装备后照亮周围；砍树倍率 1.0，伤害 1.0。"},
    spear:{name:"长矛",cat:"tool",dmg:5,chop:1.3,use:"装备后近战；伤害 5.0，砍树倍率 1.3。"},
    iron_spear:{name:"铁矛",cat:"tool",dmg:8,chop:1.3,use:"装备后近战；伤害 8.0，攻击距离 4.0 m，砍树倍率 1.3。"},
    obsidian_spear:{name:"黑曜石矛",cat:"tool",dmg:11,chop:1.4,use:"装备后近战；伤害 11.0，攻击距离 4.2 m，砍树倍率 1.4。"},
    straw_hood:{name:"草编头巾",cat:"armor",slot:"head",armor:1,use:"被动穿着；护甲 +1（头部）。"},
    straw_vest:{name:"草编护胸",cat:"armor",slot:"body",armor:2,use:"被动穿着；护甲 +2（躯干）。"},
    hide_vest:{name:"兽皮甲",cat:"armor",slot:"body",armor:4,use:"被动穿着；护甲 +4（躯干）。"},
    iron_vest:{name:"铁鳞甲",cat:"armor",slot:"body",armor:7,use:"被动穿着；护甲 +7（躯干）。"},
    straw_pads:{name:"草编护肩",cat:"armor",slot:"shoulders",armor:.5,use:"被动穿着；护甲 +0.5（肩部）。"},
    straw_bracers:{name:"草编护臂",cat:"armor",slot:"arms",armor:.4,use:"被动穿着；护甲 +0.4（臂部）。"},
    straw_belt:{name:"草编腰带",cat:"armor",slot:"belt",armor:.3,use:"被动穿着；护甲 +0.3（腰部）。"},
    straw_wraps:{name:"草编绑腿",cat:"armor",slot:"legs",armor:1,use:"被动穿着；护甲 +1（腿部）。"},
    straw_shoes:{name:"草鞋",cat:"armor",slot:"feet",armor:.3,use:"被动穿着；护甲 +0.3（脚部）。"},
    hide_shoes:{name:"皮靴",cat:"armor",slot:"feet",armor:.6,use:"被动穿着；护甲 +0.6（脚部）。"},
    iron_shoes:{name:"铁靴",cat:"armor",slot:"feet",armor:.8,use:"被动穿着；护甲 +0.8（脚部）。"},
    obsidian_shoes:{name:"黑曜石靴",cat:"armor",slot:"feet",armor:1,use:"被动穿着；护甲 +1（脚部）。"},
    /* 其余 16 件护甲：b8 tools.gd TOOL_DEFS 的 name / slot / armor 原值（合计 28 件） */
    hide_hood:{name:"兽皮帽",cat:"armor",slot:"head",armor:2,use:"被动穿着；护甲 +2（头部）。"},
    iron_helm:{name:"铁盔",cat:"armor",slot:"head",armor:3,use:"被动穿着；护甲 +3（头部）。"},
    obsidian_helm:{name:"黑曜石头盔",cat:"armor",slot:"head",armor:4,use:"被动穿着；护甲 +4（头部）。"},
    obsidian_vest:{name:"黑曜石甲",cat:"armor",slot:"body",armor:8.5,use:"被动穿着；护甲 +8.5（躯干）。"},
    hide_pads:{name:"兽皮护肩",cat:"armor",slot:"shoulders",armor:1,use:"被动穿着；护甲 +1（肩部）。"},
    iron_pads:{name:"铁肩甲",cat:"armor",slot:"shoulders",armor:1.6,use:"被动穿着；护甲 +1.6（肩部）。"},
    obsidian_pads:{name:"黑曜石护肩",cat:"armor",slot:"shoulders",armor:2,use:"被动穿着；护甲 +2（肩部）。"},
    hide_bracers:{name:"兽皮护臂",cat:"armor",slot:"arms",armor:.8,use:"被动穿着；护甲 +0.8（臂部）。"},
    iron_bracers:{name:"铁臂甲",cat:"armor",slot:"arms",armor:1.2,use:"被动穿着；护甲 +1.2（臂部）。"},
    obsidian_bracers:{name:"黑曜石护臂",cat:"armor",slot:"arms",armor:1.6,use:"被动穿着；护甲 +1.6（臂部）。"},
    hide_belt:{name:"兽皮腰带",cat:"armor",slot:"belt",armor:.6,use:"被动穿着；护甲 +0.6（腰部）。"},
    iron_belt:{name:"铁腰带",cat:"armor",slot:"belt",armor:.8,use:"被动穿着；护甲 +0.8（腰部）。"},
    obsidian_belt:{name:"黑曜石腰带",cat:"armor",slot:"belt",armor:1,use:"被动穿着；护甲 +1（腰部）。"},
    hide_wraps:{name:"兽皮护腿",cat:"armor",slot:"legs",armor:2,use:"被动穿着；护甲 +2（腿部）。"},
    iron_wraps:{name:"铁护腿",cat:"armor",slot:"legs",armor:3,use:"被动穿着；护甲 +3（腿部）。"},
    obsidian_wraps:{name:"黑曜石护腿",cat:"armor",slot:"legs",armor:4,use:"被动穿着；护甲 +4（腿部）。"},
    wood:{name:"木头",cat:"material",use:"建造与制作材料。"},
    flint:{name:"燧石",cat:"material",use:"石斧、长矛、工作台、石炉的材料。"},
    fiber:{name:"植纤维",cat:"material",use:"编绳子、绑工具、制作容器。"},
    rope:{name:"绳子",cat:"material",use:"石斧、长矛、铁器、行囊的材料。"},
    berries:{name:"浆果",cat:"food",use:"右键食用：饥饿 +8，口渴 +12。"},
    mushrooms:{name:"蘑菇",cat:"food",use:"右键食用：饥饿 +8，口渴 +5；篝火烹饪后变烤蘑菇。"},
    meat:{name:"生肉",cat:"food",use:"右键食用：饥饿 +12，口渴 +9；篝火烹饪后变熟肉。"},
    waterskin:{name:"兽皮袋",cat:"container",use:"随身道具；放在背包里即可，水边蓄水，离水口渴低时自动喝。"},
    clay_pot:{name:"陶罐",cat:"container",use:"随身道具；放在背包里即可，水边蓄满一次，离水口渴低时自动喝。"},
    backpack:{name:"行囊",cat:"container",use:"穿戴在背包行囊位；初始 20 → 30，不占主手。"},
    big_backpack:{name:"大行囊",cat:"container",use:"穿戴在背包行囊位；替换小行囊，初始 20 → 45，不占主手。"},
  };

  const ORDER = ["stone_axe","iron_axe","stone_pickaxe","iron_pickaxe","obsidian_pickaxe","torch","spear","iron_spear","obsidian_spear",
    "straw_hood","hide_hood","iron_helm","obsidian_helm","straw_vest","hide_vest","iron_vest","obsidian_vest",
    "straw_pads","hide_pads","iron_pads","obsidian_pads","straw_bracers","hide_bracers","iron_bracers","obsidian_bracers",
    "straw_belt","hide_belt","iron_belt","obsidian_belt","straw_wraps","hide_wraps","iron_wraps","obsidian_wraps",
    "straw_shoes","hide_shoes","iron_shoes","obsidian_shoes",
    "wood","flint","fiber","rope","clay","hide","snow","frost_resin","heat_stone","obsidian",
    "iron_ore","coal","iron_ingot","berries","mushrooms","meat","cooked_meat","cooked_mushroom",
    "backpack","big_backpack","waterskin","clay_pot"];

  /* 与纸色版同一份存档状态：16/20、护甲 8.2、41%、7/7 混搭、21/13/4/4 */
  const state = {
    filter: "all",
    selectedSlot: "",
    selectedItem: "",
    equipped: "stone_axe",
    ownedArmor: ["straw_hood","straw_vest","hide_vest","straw_pads","straw_bracers",
                 "straw_belt","straw_wraps","straw_shoes","hide_shoes","iron_shoes","obsidian_shoes"],
    ownedTools: ["stone_axe","torch"],
    backpack: "",
    inv: { wood:3, flint:3, fiber:3, rope:3, berries:1, mushrooms:1, waterskin:1, clay_pot:1 },
    stats: { hp:100, hunger:100, thirst:100, warmth:37.0 },
  };

  const kindOf = (id) => {
    const cat = ITEMS[id].cat;
    if (cat === "armor" || cat === "tool") return "equip";
    if (EXTRA_EQUIP.includes(id)) return "equip";
    if (FORCE_PROP.includes(id)) return "prop";
    if (cat === "material") return "material";
    return "prop";
  };
  const owned = (id) => state.ownedArmor.includes(id) || state.ownedTools.includes(id) || state.backpack === id;
  const countOf = (id) => state.inv[id] || 0;
  const cap = () => state.backpack === "big_backpack" ? 45 : state.backpack === "backpack" ? 30 : BASE_BAG_CAPACITY;
  const bagTotal = () => Object.values(state.inv).reduce((a, b) => a + b, 0);

  function armorPiece(slot) {
    let best = "", bv = -1;
    for (const id of state.ownedArmor) {
      if (ITEMS[id].slot !== slot) continue;
      if (ITEMS[id].armor > bv) { bv = ITEMS[id].armor; best = id; }
    }
    return best;
  }
  const armorValue = (id) => id ? ITEMS[id].armor : 0;
  const tierOf = (id) => id ? id.split("_")[0] : "";
  const currentSetTier = () => {
    const tiers = new Set();
    for (const s of ARMOR_ORDER) { const id = armorPiece(s); if (id) tiers.add(tierOf(id)); }
    return tiers.size === 1 ? [...tiers][0] : "";
  };
  const isFullSet = () => currentSetTier() !== "";
  function armorTotal() {
    let t = 0;
    for (const s of ARMOR_ORDER) { const id = armorPiece(s); if (id) t += armorValue(id); }
    if (isFullSet()) t += ARMOR_SET_BONUS[currentSetTier()] || 0;
    return t;
  }
  const reduction = (total) => total <= 0 ? 0 : total / (total + ARMOR_K);
  function currentSetName() {
    let worn = 0; const tiers = new Set();
    for (const s of ARMOR_ORDER) { const id = armorPiece(s); if (id) { worn++; tiers.add(tierOf(id)); } }
    if (worn === 0) return "未成套";
    if (tiers.size === 1) return TIER_NAME[[...tiers][0]] + "套";
    return "混搭";
  }
  const wornCount = () => ARMOR_ORDER.filter((s) => armorPiece(s) !== "").length;

  function visibleItems() {
    const out = [];
    for (const id of ORDER) {
      if (!ITEMS[id]) continue;
      if (state.filter !== "all" && kindOf(id) !== state.filter) continue;
      if (owned(id) && kindOf(id) === "equip") { out.push(id); continue; }
      const k = countOf(id);
      for (let i = 0; i < k; i++) out.push(id);
    }
    return out;
  }
  function filterCounts() {
    const out = { all:0, equip:0, material:0, prop:0 };
    for (const id of ORDER) {
      if (!ITEMS[id]) continue;
      const k = kindOf(id);
      const has = (k === "equip" && owned(id)) || countOf(id) > 0;
      if (!has) continue;
      out[k]++; out.all++;
    }
    return out;
  }
  function setNameAfter(slot, id) {
    const tiers = new Set(); let worn = 0;
    for (const s of ARMOR_ORDER) {
      const pid = s === slot ? id : armorPiece(s);
      if (pid) { worn++; tiers.add(tierOf(pid)); }
    }
    if (worn === 0) return "未成套";
    if (tiers.size === 1) return TIER_NAME[[...tiers][0]] + "套";
    return "混搭";
  }
  const armorCandidates = (slot, cur) => state.ownedArmor
    .filter((id) => ITEMS[id].slot === slot && id !== cur)
    .sort((a, b) => ITEMS[b].armor - ITEMS[a].armor);
  const deltaNum = (d) => Math.abs(d) < .05 ? "同值" : (d < 0 ? "−" : "+") + Math.abs(d).toFixed(1);
  function deltaTier(cur, cand) {
    if (!cur) return "新档";
    const d = TIER_ORDER.indexOf(tierOf(cand)) - TIER_ORDER.indexOf(tierOf(cur));
    if (d === 0) return "同档";
    return d > 0 ? `+${d} 档` : `−${Math.abs(d)} 档`;
  }
  function deltaPct(d) {
    const p = Math.round(d * 100);
    if (p === 0) return "0%";
    return p > 0 ? `+${p}%` : `−${Math.abs(p)}%`;
  }

  const iconSrc = (id) => "icons/" + id + ".png";
  function iconImg(id, cls) {
    const img = new Image();
    img.src = iconSrc(id); img.className = cls || ""; img.alt = ""; img.draggable = false;
    return img;
  }

  /* ui_glyph.gd：24 基准 / 2 px 线 / 只描边 */
  function glyph(kind, color) {
    const s = `fill="none" stroke="${color}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"`;
    let body = "";
    if (kind === "heart") {
      const pts = [];
      for (let i = 0; i <= 40; i++) {
        const t = Math.PI * 2 * i / 40;
        const x = 16 * Math.pow(Math.sin(t), 3);
        const y = 13 * Math.cos(t) - 5 * Math.cos(2 * t) - 2 * Math.cos(3 * t) - Math.cos(4 * t);
        pts.push((12 + x * .62).toFixed(2) + "," + (11 - y * .62).toFixed(2));
      }
      body = `<polyline points="${pts.join(" ")}" ${s}/>`;
    } else if (kind === "water") {
      body = `<path d="M6.5 12.9 L12 3 L17.5 12.9" ${s}/><path d="M6.4 12.9 A5.6 5.6 0 1 0 17.6 12.9" ${s}/>`;
    } else if (kind === "food") {
      body = `<circle cx="9.5" cy="14" r="5.2" ${s}/><line x1="13.2" y1="10.6" x2="18.4" y2="5.8" ${s}/><circle cx="19" cy="5.2" r="1.7" ${s}/>`;
    } else if (kind === "thermo") {
      body = `<circle cx="12" cy="18.2" r="3.2" ${s}/><line x1="10.6" y1="18" x2="10.6" y2="6" ${s}/>` +
             `<line x1="13.4" y1="18" x2="13.4" y2="6" ${s}/><path d="M10.6 6 A1.4 1.4 0 0 1 13.4 6" ${s}/>` +
             `<line x1="15.2" y1="8.5" x2="17.4" y2="8.5" ${s}/><line x1="15.2" y1="12.5" x2="17.4" y2="12.5" ${s}/>`;
    } else if (kind === "bag") {
      body = `<polygon points="5,9 19,9 20,20 4,20" ${s}/><line x1="5" y1="11" x2="19" y2="11" ${s}/>` +
             `<path d="M7.8 8.5 A4.2 4.2 0 0 1 16.2 8.5" ${s}/>`;
    }
    return `<svg viewBox="0 0 24 24" width="100%" height="100%">${body}</svg>`;
  }

  function statRows() {
    const st = state.stats;
    return [
      { key:"hp", kind:"heart", label:"生命", value:String(Math.round(st.hp)), unit:"",
        pct: st.hp / STAT_MAX, danger: st.hp <= 25, color:"var(--c-hp)" },
      { key:"hunger", kind:"food", label:"饱食", value:String(Math.round(st.hunger)), unit:"",
        pct: st.hunger / STAT_MAX, danger: st.hunger <= 12, color:"var(--c-hunger)" },
      { key:"thirst", kind:"water", label:"水分", value:String(Math.round(st.thirst)), unit:"",
        pct: st.thirst / STAT_MAX, danger: st.thirst <= 12, color:"var(--c-thirst)" },
      { key:"warmth", kind:"thermo", label:"体温", value:st.warmth.toFixed(1), unit:"℃",
        pct: (st.warmth - WARMTH_MIN) / (WARMTH_MAX - WARMTH_MIN),
        danger: (st.warmth < WARMTH_WARN_LO || st.warmth > WARMTH_WARN_HI), color:"var(--c-warmth)" },
    ];
  }

  function fit(device, winW, winH) {
    const s = Math.min(window.innerWidth / (winW || 1280), window.innerHeight / (winH || 720));
    device.style.transform = "translate(-50%, -50%) scale(" + s + ")";
  }

  return {
    SLOT_NAMES, ARMOR_ORDER, BELT_ORDER, CYCLE_ORDER, HOTKEY, TIER_COLOR, TIER_NAME, TIER_ORDER,
    ARMOR_K, ARMOR_SET_BONUS, BASE_BAG_CAPACITY, STAT_MAX, WARMTH_MIN, WARMTH_MAX,
    WARMTH_WARN_LO, WARMTH_WARN_HI, BAG_CATS, BAG_CAP_MAX, CAT_NAME, CREATURES, ITEMS, ORDER,
    state, kindOf, owned, countOf, cap, bagTotal, armorPiece, armorValue, tierOf, armorTotal,
    reduction, currentSetTier, isFullSet, currentSetName, wornCount, visibleItems, filterCounts,
    setNameAfter, armorCandidates, deltaNum, deltaTier, deltaPct, iconSrc, iconImg, glyph,
    statRows, fit,
  };
})();
