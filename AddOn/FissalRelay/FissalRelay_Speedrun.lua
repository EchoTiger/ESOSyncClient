--[[
    FissalRelay_Speedrun.lua
    Trader Reset Flip Predictor & Multi-Modal Speedrun Checklist
    Crafted by Echo & Fissal for Fissal Relay and the Redfur Guilds.

    Features:
      - Scan-first open-spot elimination: removes every trader confirmed Owned
        in the current trade week (Guild Finder sweep, Guild ID probes, Fleet sync,
        and passive reticle/chatter/trading house recon).
      - Live Vacated-Stall Deduction: highlights stalls whose prior-week guild
        already relocated elsewhere or probed empty with no kiosk this week.
      - Historical Openness Scoring: offline + live `FR.KioskResetIntel` churn,
        past vacancy frequency, tier accessibility, and multi-stall hub grouping.
      - Multi-Modal Fastest Teleport Engine (113 hubs / 288 traders):
          1. Owned Exterior-Shortcut Housing (RequestJumpToHouse(houseId, true))
          2. Closest Unlocked Wayshrine (FastTravelToNode(nodeIndex))
          3. Owned Fallback House in Zone (0g)
          4. Online Group / Friend / Guild Member in Zone (0g)
      - Draggable Floating Speedrun HUD + Auto-Advance on Passive Reticle Recon.
]]--

FissalRelay = FissalRelay or {}
local FR = FissalRelay

-- Static 288-trader historical baseline (offline fallback before server sync)
FR.STATIC_KIOSK_INTEL = {
    ["Adagwen"] = { churn = 0.334, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Adainji"] = { churn = 0.495, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Adiblargo"] = { churn = 0.444, vac = 2, pres = 87, tier = "chapter_hub" },
    ["Aerchith"] = { churn = 0.43, vac = 1, pres = 95, tier = "capital_hub" },
    ["Ah-Zish"] = { churn = 0.389, vac = 0, pres = 95, tier = "capital_hub" },
    ["Aki-Osheeja"] = { churn = 0.501, vac = 0, pres = 64, tier = "minor_town" },
    ["Alareth"] = { churn = 0.458, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Aldam Urvyn"] = { churn = 0.474, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Alisewen"] = { churn = 0.468, vac = 1, pres = 80, tier = "major_city" },
    ["Alvura Thenim"] = { churn = 0.481, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Ambalor"] = { churn = 0.51, vac = 0, pres = 64, tier = "minor_town" },
    ["Ambarys Teran"] = { churn = 0.219, vac = 0, pres = 64, tier = "minor_town" },
    ["Amirudda"] = { churn = 0.451, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Amwuana"] = { churn = 0.38, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Aniama"] = { churn = 0.411, vac = 0, pres = 64, tier = "minor_town" },
    ["Arnyeana"] = { churn = 0.14, vac = 0, pres = 80, tier = "major_city" },
    ["Artura Pamarc"] = { churn = 0.477, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Arver Falos"] = { churn = 0.455, vac = 0, pres = 64, tier = "minor_town" },
    ["Arzalaya"] = { churn = 0.414, vac = 0, pres = 64, tier = "minor_town" },
    ["Atazha"] = { churn = 0.115, vac = 0, pres = 96, tier = "chapter_hub" },
    ["Atheval"] = { churn = 0.381, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Atin"] = { churn = 0.214, vac = 0, pres = 95, tier = "capital_hub" },
    ["Azarati"] = { churn = 0.351, vac = 0, pres = 95, tier = "capital_hub" },
    ["Balver Sarvani"] = { churn = 0.414, vac = 1, pres = 80, tier = "major_city" },
    ["Begok"] = { churn = 0.474, vac = 1, pres = 52, tier = "outlaw_refuge" },
    ["Bezaiq"] = { churn = 0.358, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Bixitleesh"] = { churn = 0.499, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Bodfira"] = { churn = 0.433, vac = 0, pres = 64, tier = "minor_town" },
    ["Bodsa Manas"] = { churn = 0.461, vac = 1, pres = 64, tier = "minor_town" },
    ["Bols Thirandus"] = { churn = 0.299, vac = 0, pres = 97, tier = "capital_hub" },
    ["Borgrara"] = { churn = 0.603, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Brara Hlaalo"] = { churn = 0.148, vac = 0, pres = 80, tier = "major_city" },
    ["Bredromathor"] = { churn = 0.307, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Brighortan"] = { churn = 0.48, vac = 2, pres = 64, tier = "minor_town" },
    ["Camyaale"] = { churn = 0.403, vac = 0, pres = 72, tier = "minor_town" },
    ["Canda"] = { churn = 0, vac = 0, pres = 94, tier = "major_city" },
    ["Carillda"] = { churn = 0.2, vac = 0, pres = 80, tier = "major_city" },
    ["Celorien"] = { churn = 0.277, vac = 1, pres = 80, tier = "major_city" },
    ["Cerweriell"] = { churn = 0.334, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Commerce Delegate"] = { churn = 0.315, vac = 0, pres = 64, tier = "minor_town" },
    ["Dahnadreel"] = { churn = 0.436, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Dandras Omayn"] = { churn = 0.553, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Daynas Sadrano"] = { churn = 0.389, vac = 0, pres = 64, tier = "minor_town" },
    ["Deras Golathyn"] = { churn = 0.416, vac = 0, pres = 80, tier = "major_city" },
    ["Dion Hassildor"] = { churn = 0.532, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Donnaelain"] = { churn = 0.315, vac = 0, pres = 90, tier = "major_city" },
    ["Dosa"] = { churn = 0.482, vac = 0, pres = 80, tier = "major_city" },
    ["Dromash"] = { churn = 0.342, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Dugugikh"] = { churn = 0.37, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Dulia"] = { churn = 0.6, vac = 0, pres = 48, tier = "starter_island" },
    ["Emuin"] = { churn = 0.326, vac = 0, pres = 72, tier = "minor_town" },
    ["Endoriell"] = { churn = 0.184, vac = 0, pres = 98, tier = "capital_hub" },
    ["Eralian"] = { churn = 0.37, vac = 0, pres = 80, tier = "major_city" },
    ["Erluramur"] = { churn = 0.532, vac = 0, pres = 64, tier = "minor_town" },
    ["Erwurlde"] = { churn = 0.186, vac = 0, pres = 98, tier = "capital_hub" },
    ["Essilion"] = { churn = 0.405, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Estilldo"] = { churn = 0.332, vac = 0, pres = 95, tier = "capital_hub" },
    ["Faedre"] = { churn = 0.189, vac = 0, pres = 80, tier = "major_city" },
    ["Faelemar"] = { churn = 0.332, vac = 0, pres = 64, tier = "minor_town" },
    ["Falani"] = { churn = 0.175, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Fanwyearie"] = { churn = 0.488, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Fanyehha"] = { churn = 0.547, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Farul"] = { churn = 0.37, vac = 0, pres = 64, tier = "minor_town" },
    ["Farvyn Rethan"] = { churn = 0.6, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Felayn Uvaram"] = { churn = 0.438, vac = 0, pres = 64, tier = "minor_town" },
    ["Fendros Faryon"] = { churn = 0.318, vac = 1, pres = 72, tier = "minor_town" },
    ["Feran Relenim"] = { churn = 0.452, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Ferzhela"] = { churn = 0.458, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Fintilorwe"] = { churn = 0.272, vac = 0, pres = 97, tier = "capital_hub" },
    ["Florentina Verus"] = { churn = 0.094, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Fortis Asina"] = { churn = 0.493, vac = 5, pres = 87, tier = "chapter_hub" },
    ["Frenidela"] = { churn = 0.337, vac = 0, pres = 72, tier = "minor_town" },
    ["Furnvekh"] = { churn = 0.443, vac = 4, pres = 64, tier = "minor_town" },
    ["Galam Seleth"] = { churn = 0.479, vac = 0, pres = 48, tier = "starter_island" },
    ["Galis Andalen"] = { churn = 0.214, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Gals Fendyn"] = { churn = 0.052, vac = 0, pres = 98, tier = "capital_hub" },
    ["Gananith"] = { churn = 0.31, vac = 0, pres = 80, tier = "major_city" },
    ["Gasheg"] = { churn = 0.471, vac = 1, pres = 72, tier = "minor_town" },
    ["Gathewen"] = { churn = 0.521, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Geeh-Sakka"] = { churn = 0.537, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Gei"] = { churn = 0.491, vac = 2, pres = 64, tier = "minor_town" },
    ["Ghatrugh"] = { churn = 0.49, vac = 0, pres = 48, tier = "starter_island" },
    ["Ghobargh"] = { churn = 0.378, vac = 0, pres = 72, tier = "minor_town" },
    ["Ghogurz"] = { churn = 0.504, vac = 1, pres = 80, tier = "major_city" },
    ["Gilur Vules"] = { churn = 0.259, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Ginette Malarelie"] = { churn = 0.334, vac = 0, pres = 64, tier = "minor_town" },
    ["Gir-Ta"] = { churn = 0.455, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Glaetaldo"] = { churn = 0.34, vac = 1, pres = 64, tier = "minor_town" },
    ["Glegokh"] = { churn = 0.26, vac = 0, pres = 90, tier = "major_city" },
    ["Glorgzorgo"] = { churn = 0.405, vac = 0, pres = 64, tier = "minor_town" },
    ["Glothozug"] = { churn = 0.397, vac = 1, pres = 64, tier = "minor_town" },
    ["Goh"] = { churn = 0.2, vac = 0, pres = 97, tier = "capital_hub" },
    ["Golgakul"] = { churn = 0.452, vac = 0, pres = 64, tier = "minor_town" },
    ["Goudadul"] = { churn = 0.356, vac = 0, pres = 72, tier = "minor_town" },
    ["Grobert Agnan"] = { churn = 0.353, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Grudogg"] = { churn = 0.323, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Guzg"] = { churn = 0.447, vac = 3, pres = 38, tier = "rural_outpost" },
    ["Halash"] = { churn = 0.395, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Harzdak"] = { churn = 0.447, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Hasiwen"] = { churn = 0.31, vac = 0, pres = 72, tier = "minor_town" },
    ["Hayaia"] = { churn = 0.112, vac = 0, pres = 98, tier = "capital_hub" },
    ["Heat-On-Scales"] = { churn = 0.386, vac = 0, pres = 94, tier = "major_city" },
    ["Henriette Panoit"] = { churn = 0.389, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Huleida"] = { churn = 0.409, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Huzzin"] = { churn = 0.373, vac = 0, pres = 92, tier = "chapter_hub" },
    ["Iannianith"] = { churn = 0.329, vac = 0, pres = 97, tier = "capital_hub" },
    ["Inishez"] = { churn = 0.447, vac = 0, pres = 48, tier = "starter_island" },
    ["Innryk"] = { churn = 0.373, vac = 1, pres = 87, tier = "chapter_hub" },
    ["Irg"] = { churn = 0.292, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Irna Dren"] = { churn = 0.34, vac = 0, pres = 92, tier = "chapter_hub" },
    ["J'zaraer"] = { churn = 0.318, vac = 0, pres = 80, tier = "major_city" },
    ["Jabariq"] = { churn = 0.234, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Jaflinna Snow-born"] = { churn = 0.436, vac = 0, pres = 64, tier = "minor_town" },
    ["Jahim"] = { churn = 0.464, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Jalaima"] = { churn = 0.438, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Janne Jonnicent"] = { churn = 0.373, vac = 5, pres = 52, tier = "outlaw_refuge" },
    ["Jee-Ma"] = { churn = 0.184, vac = 0, pres = 80, tier = "major_city" },
    ["Jeelus-Lei"] = { churn = 0.395, vac = 0, pres = 80, tier = "major_city" },
    ["Jena Calvus"] = { churn = 0.438, vac = 0, pres = 96, tier = "chapter_hub" },
    ["Jotep-Mota"] = { churn = 0.344, vac = 0, pres = 64, tier = "minor_town" },
    ["Junal-Nakal"] = { churn = 0.225, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Kaale"] = { churn = 0.414, vac = 0, pres = 64, tier = "minor_town" },
    ["Keen-Eyes"] = { churn = 0.195, vac = 0, pres = 90, tier = "major_city" },
    ["Keltorgan"] = { churn = 0.464, vac = 5, pres = 64, tier = "minor_town" },
    ["Kemshelar"] = { churn = 0.311, vac = 5, pres = 87, tier = "chapter_hub" },
    ["Khalatah"] = { churn = 0.167, vac = 0, pres = 80, tier = "major_city" },
    ["Kharg"] = { churn = 0.521, vac = 1, pres = 38, tier = "rural_outpost" },
    ["Laknar"] = { churn = 0.304, vac = 0, pres = 80, tier = "major_city" },
    ["Lanirsare"] = { churn = 0.332, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Laytiva Sendris"] = { churn = 0.488, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Lejesha"] = { churn = 0.34, vac = 0, pres = 64, tier = "minor_town" },
    ["Lhotahir"] = { churn = 0.478, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Lianorien"] = { churn = 0.466, vac = 0, pres = 80, tier = "major_city" },
    ["Livia Tappo"] = { churn = 0.446, vac = 3, pres = 64, tier = "minor_town" },
    ["Llether Nilem"] = { churn = 0.373, vac = 0, pres = 80, tier = "major_city" },
    ["Logogru"] = { churn = 0.553, vac = 0, pres = 80, tier = "major_city" },
    ["Lorthodaer"] = { churn = 0.013, vac = 0, pres = 96, tier = "chapter_hub" },
    ["Luz"] = { churn = 0.268, vac = 2, pres = 80, tier = "major_city" },
    ["M'deshargo"] = { churn = 0.57, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Ma'jidid"] = { churn = 0.458, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Mabit"] = { churn = 0.37, vac = 0, pres = 80, tier = "major_city" },
    ["Maelanrith"] = { churn = 0.471, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Maevolk"] = { churn = 0.403, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Maguzak"] = { churn = 0.411, vac = 1, pres = 64, tier = "minor_town" },
    ["Mahadal at-Bergama"] = { churn = 0.389, vac = 0, pres = 64, tier = "minor_town" },
    ["Mahrahdr"] = { churn = 0.4, vac = 0, pres = 64, tier = "minor_town" },
    ["Majdawa"] = { churn = 0.463, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Majhasur"] = { churn = 0.523, vac = 0, pres = 64, tier = "minor_town" },
    ["Makkhzahr"] = { churn = 0.353, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Makmargo"] = { churn = 0.463, vac = 0, pres = 48, tier = "starter_island" },
    ["Malirzzaka"] = { churn = 0.449, vac = 1, pres = 38, tier = "rural_outpost" },
    ["Mandyl"] = { churn = 0.353, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Mani"] = { churn = 0.458, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Manidah"] = { churn = 0.34, vac = 0, pres = 64, tier = "minor_town" },
    ["Marbilah"] = { churn = 0.455, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Marcelle Fanis"] = { churn = 0.199, vac = 2, pres = 87, tier = "chapter_hub" },
    ["Marilia Verethi"] = { churn = 0.514, vac = 0, pres = 64, tier = "minor_town" },
    ["Mauhoth"] = { churn = 0.203, vac = 0, pres = 96, tier = "chapter_hub" },
    ["Meden Berendus"] = { churn = 0.556, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Mengilwaen"] = { churn = 0.441, vac = 0, pres = 90, tier = "major_city" },
    ["Mervs Sarys"] = { churn = 0.241, vac = 0, pres = 80, tier = "major_city" },
    ["Mizul"] = { churn = 0.444, vac = 0, pres = 97, tier = "capital_hub" },
    ["Mogazgur"] = { churn = 0.397, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Morborgol"] = { churn = 0.449, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Morg"] = { churn = 0.077, vac = 0, pres = 95, tier = "capital_hub" },
    ["Muheh"] = { churn = 0.184, vac = 0, pres = 94, tier = "major_city" },
    ["Murgoz"] = { churn = 0.318, vac = 0, pres = 80, tier = "major_city" },
    ["Murgrud"] = { churn = 0.523, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Muslabliz"] = { churn = 0.356, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Naerorien"] = { churn = 0.378, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Nagrul gro-Stugbaz"] = { churn = 0.233, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Naifineh"] = { churn = 0.266, vac = 0, pres = 97, tier = "capital_hub" },
    ["Nakmargo"] = { churn = 0.307, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Nameel"] = { churn = 0.071, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Nardhil Barys"] = { churn = 0.321, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Narkhukulg"] = { churn = 0.501, vac = 1, pres = 52, tier = "outlaw_refuge" },
    ["Narril"] = { churn = 0.482, vac = 0, pres = 64, tier = "minor_town" },
    ["Nelvon Galen"] = { churn = 0.51, vac = 0, pres = 90, tier = "major_city" },
    ["Nindenel"] = { churn = 0.477, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Nirshala"] = { churn = 0.351, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Nirywy"] = { churn = 0.222, vac = 0, pres = 64, tier = "minor_town" },
    ["Nistyniel"] = { churn = 0.479, vac = 0, pres = 80, tier = "major_city" },
    ["Noveni Adrano"] = { churn = 0.118, vac = 0, pres = 64, tier = "minor_town" },
    ["Nowajan"] = { churn = 0.529, vac = 0, pres = 64, tier = "minor_town" },
    ["Ohanath"] = { churn = 0.329, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Onurai-Maht"] = { churn = 0.485, vac = 0, pres = 64, tier = "minor_town" },
    ["Oorgurn"] = { churn = 0.553, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Ordasha"] = { churn = 0.449, vac = 0, pres = 64, tier = "minor_town" },
    ["Ornyenque"] = { churn = 0.477, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Orstag"] = { churn = 0.121, vac = 0, pres = 64, tier = "minor_town" },
    ["Panersewen"] = { churn = 0.263, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Parvaia"] = { churn = 0.26, vac = 0, pres = 80, tier = "major_city" },
    ["Praxedes Vestalis"] = { churn = 0.491, vac = 1, pres = 87, tier = "chapter_hub" },
    ["Pugereau Laffoon"] = { churn = 0.357, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Qanliz"] = { churn = 0.556, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Quelilmor"] = { churn = 0.441, vac = 0, pres = 64, tier = "minor_town" },
    ["Ramzasa"] = { churn = 0.271, vac = 0, pres = 80, tier = "major_city" },
    ["Ravam Sedas"] = { churn = 0.342, vac = 0, pres = 64, tier = "minor_town" },
    ["Razgugul"] = { churn = 0.293, vac = 0, pres = 98, tier = "capital_hub" },
    ["Razzamin"] = { churn = 0.268, vac = 1, pres = 87, tier = "chapter_hub" },
    ["Relieves-Burdens"] = { churn = 0.175, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Renzaiq"] = { churn = 0.419, vac = 5, pres = 38, tier = "rural_outpost" },
    ["Rialilrin"] = { churn = 0.392, vac = 0, pres = 92, tier = "chapter_hub" },
    ["Rinami"] = { churn = 0.153, vac = 0, pres = 96, tier = "chapter_hub" },
    ["Rinedel"] = { churn = 0.537, vac = 0, pres = 64, tier = "minor_town" },
    ["Ronuril"] = { churn = 0.425, vac = 0, pres = 94, tier = "major_city" },
    ["Roudi"] = { churn = 0.129, vac = 0, pres = 72, tier = "minor_town" },
    ["Rubyn Denile"] = { churn = 0.225, vac = 0, pres = 92, tier = "chapter_hub" },
    ["Runethyne Brenur"] = { churn = 0.333, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Runik"] = { churn = 0.468, vac = 0, pres = 64, tier = "minor_town" },
    ["Ruxultav"] = { churn = 0.477, vac = 0, pres = 64, tier = "minor_town" },
    ["Saden Sarvani"] = { churn = 0.436, vac = 0, pres = 64, tier = "minor_town" },
    ["Saymimah"] = { churn = 0.392, vac = 1, pres = 80, tier = "major_city" },
    ["Sebastian Brutya"] = { churn = 0.422, vac = 0, pres = 96, tier = "chapter_hub" },
    ["Seeks-Better-Deals"] = { churn = 0.537, vac = 0, pres = 64, tier = "minor_town" },
    ["Shakh"] = { churn = 0.378, vac = 0, pres = 72, tier = "minor_town" },
    ["Shakhrath"] = { churn = 0.411, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Shamuniz"] = { churn = 0.553, vac = 0, pres = 48, tier = "starter_island" },
    ["Sharaddargo"] = { churn = 0.46, vac = 1, pres = 52, tier = "outlaw_refuge" },
    ["Sharflekh"] = { churn = 0.364, vac = 2, pres = 64, tier = "minor_town" },
    ["Shargalash"] = { churn = 0.211, vac = 0, pres = 64, tier = "minor_town" },
    ["Shelzaka"] = { churn = 0.332, vac = 0, pres = 90, tier = "major_city" },
    ["Shiniraer"] = { churn = 0.353, vac = 0, pres = 94, tier = "major_city" },
    ["Shiny-Trades"] = { churn = 0.468, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Shogarz"] = { churn = 0.247, vac = 0, pres = 64, tier = "minor_town" },
    ["Shuhasa"] = { churn = 0.356, vac = 0, pres = 90, tier = "major_city" },
    ["Shuliish"] = { churn = 0.493, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Shuruthikh"] = { churn = 0.317, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Sihrimaya"] = { churn = 0.546, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Silver-Scales"] = { churn = 0.37, vac = 1, pres = 80, tier = "major_city" },
    ["Sintilfalion"] = { churn = 0.367, vac = 0, pres = 80, tier = "major_city" },
    ["Snegbug"] = { churn = 0.578, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Stephenn Surilie"] = { churn = 0.436, vac = 0, pres = 64, tier = "minor_town" },
    ["Syalleth"] = { churn = 0.626, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Synnolian Entius"] = { churn = 0.314, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Talen-Dum"] = { churn = 0.468, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Talwullaure"] = { churn = 0.285, vac = 0, pres = 92, tier = "chapter_hub" },
    ["Tanur Llervu"] = { churn = 0.118, vac = 0, pres = 80, tier = "major_city" },
    ["Tar-Shehs"] = { churn = 0.384, vac = 2, pres = 72, tier = "minor_town" },
    ["Telvon Arobar"] = { churn = 0.463, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Tendir Vlaren"] = { churn = 0.548, vac = 8, pres = 72, tier = "minor_town" },
    ["Teromawen"] = { churn = 0.258, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Terorne"] = { churn = 0.532, vac = 0, pres = 80, tier = "major_city" },
    ["Thaloril"] = { churn = 0.444, vac = 1, pres = 64, tier = "minor_town" },
    ["Thredis"] = { churn = 0.413, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Through-Gilded-Eyes"] = { churn = 0.233, vac = 0, pres = 98, tier = "capital_hub" },
    ["Tildinfanya"] = { churn = 0.391, vac = 0, pres = 64, tier = "minor_town" },
    ["Tilinarie"] = { churn = 0.299, vac = 0, pres = 64, tier = "minor_town" },
    ["Trallinarian"] = { churn = 0.38, vac = 1, pres = 87, tier = "chapter_hub" },
    ["Tredyn Daram"] = { churn = 0.463, vac = 0, pres = 95, tier = "capital_hub" },
    ["Tuhdri"] = { churn = 0.318, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Tuls Madryon"] = { churn = 0.254, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Tuxutl"] = { churn = 0.439, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Ulyn Marys"] = { churn = 0.416, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Uraacil"] = { churn = 0.46, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Urvel Hlaren"] = { churn = 0.31, vac = 0, pres = 80, tier = "major_city" },
    ["Ushataga"] = { churn = 0.387, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Utzaei"] = { churn = 0.34, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Uurwaerion"] = { churn = 0.444, vac = 0, pres = 80, tier = "major_city" },
    ["Uzarrur"] = { churn = 0.405, vac = 0, pres = 64, tier = "minor_town" },
    ["Vaelelanda"] = { churn = 0.182, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Valowende"] = { churn = 0.449, vac = 3, pres = 64, tier = "minor_town" },
    ["Vals Salvani"] = { churn = 0.334, vac = 1, pres = 72, tier = "minor_town" },
    ["Values-Many-Things"] = { churn = 0.436, vac = 0, pres = 64, tier = "minor_town" },
    ["Var the Vague"] = { churn = 0.541, vac = 0, pres = 64, tier = "minor_town" },
    ["Varandia"] = { churn = 0.362, vac = 0, pres = 64, tier = "minor_town" },
    ["Ven"] = { churn = 0.351, vac = 0, pres = 64, tier = "minor_town" },
    ["Vesakta"] = { churn = 0.395, vac = 1, pres = 64, tier = "minor_town" },
    ["Victoire Madach"] = { churn = 0.437, vac = 0, pres = 64, tier = "minor_town" },
    ["Vinder Hlaran"] = { churn = 0.378, vac = 0, pres = 80, tier = "major_city" },
    ["Virwen"] = { churn = 0.353, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Virwillaure"] = { churn = 0.31, vac = 0, pres = 80, tier = "major_city" },
    ["Vorh"] = { churn = 0.364, vac = 6, pres = 72, tier = "minor_town" },
    ["Walks-In-Leaves"] = { churn = 0.31, vac = 0, pres = 97, tier = "capital_hub" },
    ["Wita"] = { churn = 0.365, vac = 0, pres = 38, tier = "rural_outpost" },
    ["Wusava"] = { churn = 0.521, vac = 3, pres = 64, tier = "minor_town" },
    ["Wyn Serpe"] = { churn = 0.402, vac = 15, pres = 87, tier = "chapter_hub" },
    ["Xokomar"] = { churn = 0.581, vac = 0, pres = 64, tier = "minor_town" },
    ["Yat"] = { churn = 0.356, vac = 0, pres = 80, tier = "major_city" },
    ["Yggurz Strongbow"] = { churn = 0.288, vac = 0, pres = 92, tier = "chapter_hub" },
    ["Zagh gro-Stugh"] = { churn = 0.093, vac = 0, pres = 64, tier = "minor_town" },
    ["Zarum"] = { churn = 0.29, vac = 0, pres = 98, tier = "capital_hub" },
    ["Zenelaz"] = { churn = 0.288, vac = 0, pres = 64, tier = "minor_town" },
    ["Zino"] = { churn = 0.323, vac = 4, pres = 72, tier = "minor_town" },
    ["Zoe Frernile"] = { churn = 0.237, vac = 0, pres = 87, tier = "chapter_hub" },
    ["Zulgozu"] = { churn = 0.538, vac = 0, pres = 52, tier = "outlaw_refuge" },
    ["Zunlog"] = { churn = 0.477, vac = 13, pres = 64, tier = "minor_town" },
    ["Zuugozag"] = { churn = 0.33, vac = 1, pres = 87, tier = "chapter_hub" },
}

local function CleanEsoStr(str)
    if not str or type(str) ~= "string" then return "" end
    return str:gsub("%^[A-Za-z]+", ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function NormKey(str)
    if not str or type(str) ~= "string" then return "" end
    local s = CleanEsoStr(str):lower()
    s = s:gsub("['\226\128\153`%-]", "")
    s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

FR.ZONE_ESO_ALIASES = {
    ["ALIK'R DESERT"]      = { "Alik'r Desert" },
    ["AURIDON"]            = { "Auridon" },
    ["BAL FOYEN"]          = { "Bal Foyen" },
    ["BANGKORAI"]          = { "Bangkorai" },
    ["BETNIKH"]            = { "Betnikh" },
    ["BLACKWOOD"]          = { "Blackwood" },
    ["BLEAKROCK"]          = { "Bleakrock Isle", "Bleakrock" },
    ["CLOCKWORK CITY"]     = { "Clockwork City", "Brass Fortress", "The Brass Fortress" },
    ["COLDHARBOUR"]        = { "Coldharbour" },
    ["CRAGLORN"]           = { "Craglorn" },
    ["DESHAAN"]            = { "Deshaan" },
    ["EASTMARCH"]          = { "Eastmarch" },
    ["FARGRAVE"]           = { "Fargrave", "Fargrave City District", "The Deadlands", "Deadlands" },
    ["GALEN"]              = { "Galen", "Galen and Y'ffelon" },
    ["GLENUMBRA"]          = { "Glenumbra" },
    ["GOLD COAST"]         = { "Gold Coast" },
    ["GRAHTWOOD"]          = { "Grahtwood" },
    ["GREENSHADE"]         = { "Greenshade" },
    ["HEWS BANE"]          = { "Hew's Bane", "Abah's Landing" },
    ["HIGH ISLE"]          = { "High Isle", "High Isle and Amenos" },
    ["KHENARTHI'S ROOST"]  = { "Khenarthi's Roost" },
    ["MALABAL TOR"]        = { "Malabal Tor" },
    ["MURKMIRE"]           = { "Murkmire" },
    ["NORTHERN ELSWEYR"]   = { "Northern Elsweyr" },
    ["REAPERS MARCH"]      = { "Reaper's March" },
    ["RIVENSPIRE"]         = { "Rivenspire" },
    ["SHADOWFEN"]          = { "Shadowfen" },
    ["SOLSTICE"]           = { "Solstice", "Western Solstice", "Eastern Solstice" },
    ["SOUTHERN ELSWEYR"]   = { "Southern Elsweyr" },
    ["STONEFALLS"]         = { "Stonefalls" },
    ["STORMHAVEN"]         = { "Stormhaven" },
    ["STROS M'KAI"]        = { "Stros M'Kai" },
    ["SUMMERSET"]          = { "Summerset" },
    ["TELVANNI PENINSULA"] = { "Telvanni Peninsula", "Necrom" },
    ["THE REACH"]          = { "The Reach", "Markarth" },
    ["THE RIFT"]           = { "The Rift" },
    ["VVARDENFELL"]        = { "Vvardenfell" },
    ["WEST WEALD"]         = { "West Weald" },
    ["WESTERN SKYRIM"]     = { "Western Skyrim" },
    ["WROTHGAR"]           = { "Wrothgar" },
}

-- Complete 113-Hub Curated Speedrun Teleport Routes (100% coverage of all 288 traders)
FR.HUB_SPEEDRUN_ROUTES = {
    ["alik'r desert|bergama"] = {
        wayshrines = { "Bergama Wayshrine" },
        houses = { { names = { "House of the Silent Magnifico" }, outsideFaster = false, sprintHint = "From Bergama Wayshrine: Lejesha is just N in town" } },
        shrineHint = "Stall (Lejesha) just N of Bergama Wayshrine",
    },
    ["alik'r desert|morwha's bounty"] = {
        wayshrines = { "Morwha's Bounty Wayshrine" },
        shrineHint = "Stall (Manidah) steps from Morwha's Bounty Wayshrine",
    },
    ["alik'r desert|sentinel"] = {
        wayshrines = { "Sentinel Wayshrine" },
        houses = { { names = { "Sisters of the Sands Apartment" }, outsideFaster = true, sprintHint = "Inn exit -> sprint S down steps to 5 Sentinel stalls" } },
        shrineHint = "5 stalls in Sentinel central market plaza",
    },
    ["alik'r desert|sentinel - refuge"] = {
        wayshrines = { "Sentinel Wayshrine" },
        houses = { { names = { "Sisters of the Sands Apartment" }, outsideFaster = true, sprintHint = "Inn exit -> NE alley down into Sentinel Outlaws Refuge" } },
        shrineHint = "Enter Sentinel Outlaws Refuge hatch NE of town",
    },
    ["auridon|firsthold"] = {
        wayshrines = { "Firsthold Wayshrine" },
        shrineHint = "Stall (Panersewen) right across courtyard from shrine",
    },
    ["auridon|skywatch"] = {
        wayshrines = { "Skywatch Wayshrine" },
        houses = { { names = { "Barbed Hook Private Room" }, outsideFaster = true, sprintHint = "Inn exit -> turn right into 5 Skywatch market stalls" } },
        shrineHint = "Sprint E into Skywatch market square (5 stalls)",
    },
    ["auridon|vulkhel guard"] = {
        wayshrines = { "Vulkhel Guard Wayshrine" },
        houses = { { names = { "Mara's Kiss Public House" }, outsideFaster = true, sprintHint = "Inn exit -> Carillda stands beside plaza steps" } },
        shrineHint = "Carillda stands W of Vulkhel Guard shrine",
    },
    ["auridon|vulkhel guard - refuge"] = {
        wayshrines = { "Vulkhel Guard Wayshrine" },
        houses = { { names = { "Mara's Kiss Public House" }, outsideFaster = true, sprintHint = "Inn exit -> SW docks Outlaws Refuge entrance" } },
        shrineHint = "Refuge entrance along SW docks wall",
    },
    ["bal foyen|dhalmora"] = {
        wayshrines = { "Dhalmora Wayshrine" },
        houses = { { names = { "Humblemud" }, outsideFaster = true, sprintHint = "Humblemud Outside -> Galam Seleth is 4s up hill" } },
        shrineHint = "Sprint NE into Dhalmora center (Galam Seleth)",
    },
    ["bangkorai|bangorai pass"] = {
        wayshrines = { "Bangkorai Pass Wayshrine" },
        shrineHint = "Malirzzaka stands beside Bangkorai Pass Wayshrine",
    },
    ["bangkorai|evermore"] = {
        wayshrines = { "Evermore Wayshrine" },
        houses = { { names = { "Mournoth Keep", "Onsi's Breath" }, outsideFaster = false, sprintHint = "Evermore shrine is faster; house is 0g zone jump" } },
        shrineHint = "5 stalls steps SW of Evermore Wayshrine",
    },
    ["bangkorai|evermore - refuge"] = {
        wayshrines = { "Evermore Wayshrine" },
        houses = { { names = { "Mournoth Keep", "Onsi's Breath" }, outsideFaster = false, sprintHint = "Evermore shrine -> S riverbank Refuge hatch" } },
        shrineHint = "Drop S to river wall for Evermore Outlaws Refuge",
    },
    ["bangkorai|hallin's stand"] = {
        wayshrines = { "Hallin's Stand Wayshrine" },
        houses = { { names = { "Twin Arches" }, outsideFaster = true, sprintHint = "Twin Arches Outside -> ride N directly into Hallin's Stand" } },
        shrineHint = "Glorgzorgo stands by Hallin's Stand road",
    },
    ["betnikh|stonetooth"] = {
        wayshrines = { "Stonetooth Wayshrine", "Stonetooth Fortress Wayshrine" },
        shrineHint = "Ghatrugh stands inside Stonetooth Fortress yard",
    },
    ["blackwood|leyawiin"] = {
        wayshrines = { "Leyawiin Wayshrine", "Leyawiin Outskirts Wayshrine" },
        houses = { { names = { "Pilgrim's Rest", "Water's Edge" }, outsideFaster = true, sprintHint = "Pilgrim's Rest Outside -> sprint S across plaza to 6 stalls" } },
        shrineHint = "6 stalls grouped in Leyawiin central market",
    },
    ["blackwood|leyawiin - refuge"] = {
        wayshrines = { "Leyawiin Wayshrine", "Leyawiin Outskirts Wayshrine" },
        houses = { { names = { "Water's Edge", "Pilgrim's Rest" }, outsideFaster = true, sprintHint = "Water's Edge / Pilgrim's Rest -> NW river gate Refuge" } },
        shrineHint = "Refuge entrance along NW Leyawiin canal",
    },
    ["bleakrock|bleakrock"] = {
        wayshrines = { "Bleakrock Wayshrine", "Bleakrock Village Wayshrine" },
        shrineHint = "Inishez stands in Bleakrock Village center",
    },
    ["clockwork city|brass fortress"] = {
        wayshrines = { "Brass Fortress Wayshrine" },
        shrineHint = "6 stalls arranged around Brass Fortress central hub",
    },
    ["clockwork city|slag town-refuge"] = {
        wayshrines = { "Brass Fortress Wayshrine" },
        shrineHint = "Drop down Slag Town grate E of Brass Fortress",
    },
    ["coldharbour|court of contempt"] = {
        wayshrines = { "Court of Contempt Wayshrine" },
        shrineHint = "Harzdak stands just W of Court of Contempt shrine",
    },
    ["coldharbour|haj uxith"] = {
        wayshrines = { "Haj Uxith Wayshrine" },
        shrineHint = "Shuliish stands W along road from Haj Uxith shrine",
    },
    ["coldharbour|hollow city"] = {
        wayshrines = { "Hollow City Wayshrine" },
        houses = { { names = { "Coldharbour Surreal Estate" }, outsideFaster = false, sprintHint = "Hollow City shrine is inside town; Surreal Estate is 0g backup" } },
        shrineHint = "4 stalls along Hollow City central plaza",
    },
    ["craglorn|belkarth"] = {
        wayshrines = { "Belkarth Wayshrine" },
        houses = { { names = { "Domus Phrasticus" }, outsideFaster = false, sprintHint = "Belkarth shrine is right next to 7 stalls" } },
        shrineHint = "7 stalls ring plaza directly W/N of Belkarth shrine",
    },
    ["craglorn|belkarth - refuge"] = {
        wayshrines = { "Belkarth Wayshrine" },
        shrineHint = "Refuge entrance along E Belkarth river wall",
    },
    ["deshaan|mournhold"] = {
        wayshrines = { "Mournhold Wayshrine" },
        houses = {
            { names = { "The Flaming Nix Deluxe Garret" }, outsideFaster = true, sprintHint = "Flaming Nix Outside -> right in Mournhold ring (7 stalls)" },
            { names = { "Quondam Indorilia" }, outsideFaster = false, sprintHint = "Mournhold shrine is faster; Quondam Indorilia is 0g zone backup" },
        },
        shrineHint = "7 stalls form the Mournhold central circle around shrine",
    },
    ["deshaan|mournhold - refuge"] = {
        wayshrines = { "Mournhold Wayshrine" },
        houses = { { names = { "The Flaming Nix Deluxe Garret" }, outsideFaster = true, sprintHint = "Flaming Nix Outside -> Refuge sewer grate E of market" } },
        shrineHint = "Refuge hatch SE of Mournhold market circle",
    },
    ["deshaan|muth gnaar hills"] = {
        wayshrines = { "Muth Gnaar Hills Wayshrine", "Muth Gnaar Wayshrine", "Muth Gnarr Hills Wayshrine" },
        shrineHint = "Feran Relenim stands steps from Muth Gnaar Hills shrine",
    },
    ["deshaan|tal'deic grounds"] = {
        wayshrines = { "Tal'Deic Grounds Wayshrine" },
        shrineHint = "Telvon Arobar stands beside Tal'Deic Grounds shrine",
    },
    ["eastmarch|fort amol"] = {
        wayshrines = { "Fort Amol Wayshrine" },
        shrineHint = "Muslabliz stands inside Fort Amol courtyard N",
    },
    ["eastmarch|voljar meadery"] = {
        wayshrines = { "Voljar Meadery Wayshrine", "Voljar's Meadery Wayshrine", "Logging Camp Wayshrine", "Wittestadr Wayshrine" },
        shrineHint = "Alareth stands right beside Voljar Meadery Wayshrine",
    },
    ["eastmarch|windhelm"] = {
        wayshrines = { "Windhelm Wayshrine" },
        houses = { { names = { "Grymharth's Woe" }, outsideFaster = true, sprintHint = "Grymharth's Woe Outside -> steps directly into Windhelm stalls!" } },
        shrineHint = "5 stalls in Windhelm central market S of shrine",
    },
    ["eastmarch|windhelm - refuge"] = {
        wayshrines = { "Windhelm Wayshrine" },
        houses = { { names = { "Grymharth's Woe" }, outsideFaster = true, sprintHint = "Grymharth's Woe Outside -> SE steps down to Windhelm Refuge" } },
        shrineHint = "SE market stairs down to Windhelm Outlaws Refuge",
    },
    ["fargrave|fargrave - refuge"] = {
        wayshrines = { "Fargrave City District Wayshrine", "Fargrave Wayshrine", "Fargrave Outskirts Wayshrine" },
        shrineHint = "Fargrave Refuge doorway lies beneath SW Bazaar steps",
    },
    ["fargrave|fargrave city district"] = {
        wayshrines = { "Fargrave City District Wayshrine", "Fargrave Wayshrine", "Fargrave Outskirts Wayshrine" },
        houses = { { names = { "Shattered Mirror Isle" }, outsideFaster = false, sprintHint = "Fargrave shrine drops straight at the 6 Bazaar stalls" } },
        shrineHint = "6 stalls line Bazaar walkway E of Fargrave Wayshrine",
    },
    ["galen|vastyr"] = {
        wayshrines = { "Vastyr Wayshrine" },
        shrineHint = "6 stalls around Vastyr central market square",
    },
    ["galen|vastyr - refuge"] = {
        wayshrines = { "Vastyr Wayshrine" },
        shrineHint = "Vastyr Outlaws Refuge entrance by SW city gate",
    },
    ["glenumbra|daggerfall"] = {
        wayshrines = { "Daggerfall Wayshrine" },
        houses = { { names = { "Captain Margaux's Place", "The Rosy Lion" }, outsideFaster = true, sprintHint = "Captain Margaux / Rosy Lion Outside -> 5 stalls right outside!" } },
        shrineHint = "5 stalls stand right beside Daggerfall Wayshrine",
    },
    ["glenumbra|daggerfall - refuge"] = {
        wayshrines = { "Daggerfall Wayshrine" },
        houses = { { names = { "The Rosy Lion", "Captain Margaux's Place" }, outsideFaster = true, sprintHint = "Rosy Lion Outside -> SW alley grate to Daggerfall Refuge" } },
        shrineHint = "Refuge entrance in SW Daggerfall alley",
    },
    ["glenumbra|lionguard redoubt"] = {
        wayshrines = { "Lion Guard Redoubt Wayshrine", "Lionguard Redoubt Wayshrine" },
        shrineHint = "Nameel stands right outside Lion Guard Redoubt gate",
    },
    ["glenumbra|wyrd tree"] = {
        wayshrines = { "Wyrd Tree Wayshrine" },
        shrineHint = "Mogazgur stands on path NW of Wyrd Tree shrine",
    },
    ["gold coast|anvil"] = {
        wayshrines = { "Anvil Wayshrine" },
        houses = { { names = { "Linchal Grand Manor" }, outsideFaster = false, sprintHint = "Anvil shrine is closer to plaza; Linchal is 0g backup" } },
        shrineHint = "3 stalls in Anvil central plaza S across bridge",
    },
    ["gold coast|anvil - refuge"] = {
        wayshrines = { "Anvil Wayshrine" },
        shrineHint = "Anvil Refuge entrance in S docks archway",
    },
    ["gold coast|kvatch"] = {
        wayshrines = { "Kvatch Wayshrine" },
        houses = { { names = { "Linchal Grand Manor" }, outsideFaster = false, sprintHint = "Kvatch shrine sits outside main S gate -> sprint N inside" } },
        shrineHint = "3 stalls inside Kvatch main square N of shrine",
    },
    ["grahtwood|cormount"] = {
        wayshrines = { "Cormount Wayshrine" },
        shrineHint = "Nirywy stands steps from Cormount Wayshrine",
    },
    ["grahtwood|elden root"] = {
        wayshrines = { "Elden Root Wayshrine", "Elden Root Temple Wayshrine" },
        houses = { { names = { "Snugpod", "The Gorinir Estate" }, outsideFaster = false, sprintHint = "Elden Root shrine sits beside the 7 trader stalls" } },
        shrineHint = "7 stalls surround Elden Root Wayshrine courtyard",
    },
    ["grahtwood|elden root - refuge"] = {
        wayshrines = { "Elden Root Wayshrine", "Elden Root Temple Wayshrine" },
        houses = { { names = { "Snugpod" }, outsideFaster = false, sprintHint = "Elden Root shrine -> SE root entrance into Outlaws Refuge" } },
        shrineHint = "Refuge entrance in SE Elden Root root hollow",
    },
    ["grahtwood|southpoint"] = {
        wayshrines = { "Southpoint Wayshrine" },
        shrineHint = "Glothozug stands along Southpoint road W of shrine",
    },
    ["greenshade|greenheart"] = {
        wayshrines = { "Greenheart Wayshrine" },
        shrineHint = "Halash stands near Greenheart Wayshrine",
    },
    ["greenshade|marbruk"] = {
        wayshrines = { "Marbruk Wayshrine" },
        houses = { { names = { "Bouldertree Refuge" }, outsideFaster = false, sprintHint = "Marbruk shrine sits inside town right by 5 stalls" } },
        shrineHint = "5 stalls in Marbruk courtyard beside shrine",
    },
    ["greenshade|marbruk - refuge"] = {
        wayshrines = { "Marbruk Wayshrine" },
        shrineHint = "Marbruk Outlaws Refuge entrance by S bridge",
    },
    ["greenshade|verrant morass"] = {
        wayshrines = { "Verrant Morass Wayshrine" },
        shrineHint = "Seeks-Better-Deals stands near Verrant Morass shrine",
    },
    ["hews bane|abah's landing"] = {
        wayshrines = { "Abah's Landing Wayshrine" },
        houses = { { names = { "Princely Dawnlight Palace" }, outsideFaster = false, sprintHint = "Abah's Landing shrine -> 6 stalls scattered in bazaar" } },
        shrineHint = "6 stalls spread across Abah's Landing bazaar E/S",
    },
    ["hews bane|abah's landing -thieves den"] = {
        wayshrines = { "Abah's Landing Wayshrine" },
        shrineHint = "Enter Thieves Den cistern/trapdoor SE in Abah's Landing",
    },
    ["high isle|gonfalon bay"] = {
        wayshrines = { "Gonfalon Square Wayshrine", "Gonfalon Bay Wayshrine" },
        houses = { { names = { "Ancient Anchor Berth" }, outsideFaster = true, sprintHint = "Ancient Anchor Berth Outside -> quick sprint to 6 stalls" } },
        shrineHint = "6 stalls around Gonfalon Bay central plaza",
    },
    ["high isle|gonfalon bay - refuge"] = {
        wayshrines = { "Gonfalon Square Wayshrine", "Gonfalon Bay Wayshrine" },
        houses = { { names = { "Ancient Anchor Berth" }, outsideFaster = true, sprintHint = "Ancient Anchor Berth Outside -> S docks Refuge gate" } },
        shrineHint = "Refuge entrance along S Gonfalon Bay docks",
    },
    ["khenarthi's roost|mistral"] = {
        wayshrines = { "Mistral Wayshrine" },
        shrineHint = "2 stalls (Dulia, Shamuniz) N inside Mistral plaza",
    },
    ["malabal tor|bandaari"] = {
        wayshrines = { "Baandari Trading Post Wayshrine", "Baandari Wayshrine", "Baandari Post Wayshrine", "Bandaari Trading Post Wayshrine" },
        houses = { { names = { "Cyrodilic Jungle House" }, outsideFaster = true, sprintHint = "Cyrodilic Jungle House Outside -> literally steps from 5 stalls!" } },
        shrineHint = "5 stalls right inside Baandari Trading Post",
    },
    ["malabal tor|dra'bul"] = {
        wayshrines = { "Dra'bul Wayshrine" },
        shrineHint = "Ulyn Marys stands near Dra'bul Wayshrine",
    },
    ["malabal tor|valeguard"] = {
        wayshrines = { "Valeguard Wayshrine" },
        shrineHint = "Kharg stands just outside Valeguard Wayshrine",
    },
    ["malabal tor|velyn harbor - refuge"] = {
        wayshrines = { "Velyn Harbor Wayshrine" },
        shrineHint = "Galis Andalen inside Velyn Harbor Outlaws Refuge",
    },
    ["murkmire|lilmoth"] = {
        wayshrines = { "Lilmoth Wayshrine" },
        houses = { { names = { "Lakemire Xanmeer Manor" }, outsideFaster = false, sprintHint = "Lilmoth shrine sits closer to the 6 town stalls" } },
        shrineHint = "6 stalls arranged around Lilmoth plaza W of shrine",
    },
    ["murkmire|lilmoth - refuge"] = {
        wayshrines = { "Lilmoth Wayshrine" },
        shrineHint = "Lilmoth Outlaws Refuge entrance on N docks",
    },
    ["northern elsweyr|rimmen"] = {
        wayshrines = { "Rimmen Wayshrine" },
        houses = {
            { names = { "Sugar Bowl Suite" }, outsideFaster = true, sprintHint = "Sugar Bowl Suite Outside -> straight into Rimmen 6 stalls!" },
            { names = { "Hall of the Lunar Champion" }, outsideFaster = false, sprintHint = "Rimmen Wayshrine is closer; Lunar Champion is 0g backup" },
        },
        shrineHint = "6 stalls line Rimmen market square N of shrine",
    },
    ["northern elsweyr|rimmen-refuge"] = {
        wayshrines = { "Rimmen Wayshrine" },
        houses = { { names = { "Sugar Bowl Suite" }, outsideFaster = true, sprintHint = "Sugar Bowl Suite Outside -> drop to Rimmen Refuge grate" } },
        shrineHint = "Rimmen Outlaws Refuge gate beneath E canal",
    },
    ["reapers march|dune"] = {
        wayshrines = { "Dune Wayshrine" },
        shrineHint = "Uzarrur stands right outside Dune Wayshrine",
    },
    ["reapers march|rawl'kha"] = {
        wayshrines = { "Rawl'kha Wayshrine" },
        houses = { { names = { "Sleek Creek House" }, outsideFaster = false, sprintHint = "Rawl'kha Wayshrine sits right among 5 stalls; Sleek Creek is 0g backup" } },
        shrineHint = "5 stalls sit immediately around Rawl'kha Wayshrine",
    },
    ["reapers march|rawl'kha - refuge"] = {
        wayshrines = { "Rawl'kha Wayshrine" },
        houses = { { names = { "Sleek Creek House" }, outsideFaster = true, sprintHint = "Sleek Creek Outside -> Refuge rear entrance is 5s away!" } },
        shrineHint = "Rawl'kha Outlaws Refuge grate E by riverbank",
    },
    ["reapers march|vinedusk"] = {
        wayshrines = { "Vinedusk Wayshrine" },
        shrineHint = "Ambarys Teran stands near Vinedusk Wayshrine",
    },
    ["rivenspire|hoarfrost downs"] = {
        wayshrines = { "Hoarfrost Downs Wayshrine" },
        shrineHint = "Aldam Urvyn stands in Hoarfrost Downs near shrine",
    },
    ["rivenspire|oldgate"] = {
        wayshrines = { "Oldgate Wayshrine" },
        shrineHint = "Fanwyearie stands right by Oldgate Wayshrine",
    },
    ["rivenspire|shornhelm"] = {
        wayshrines = { "Shornhelm Wayshrine" },
        houses = { { names = { "Ravenhurst" }, outsideFaster = false, sprintHint = "Shornhelm shrine is right next to 5 stalls" } },
        shrineHint = "5 stalls sit immediately N/W of Shornhelm shrine",
    },
    ["rivenspire|shornhelm - refuge"] = {
        wayshrines = { "Shornhelm Wayshrine" },
        shrineHint = "Shornhelm Outlaws Refuge entrance by SW bridge",
    },
    ["shadowfen|hissmir"] = {
        wayshrines = { "Hissmir Wayshrine" },
        shrineHint = "Talen-Dum stands near Hissmir Wayshrine",
    },
    ["shadowfen|stormhold"] = {
        wayshrines = { "Stormhold Wayshrine" },
        houses = { { names = { "Stay-Moist Mansion" }, outsideFaster = false, sprintHint = "Stormhold shrine is in center; Stay-Moist is 0g backup" } },
        shrineHint = "5 stalls stand right around Stormhold Wayshrine",
    },
    ["shadowfen|stormhold - refuge"] = {
        wayshrines = { "Stormhold Wayshrine" },
        shrineHint = "Stormhold Outlaws Refuge grate by SW mudbank",
    },
    ["shadowfen|venomous fens"] = {
        wayshrines = { "Venomous Fens Wayshrine" },
        shrineHint = "Junal-Nakal stands right by Venomous Fens shrine",
    },
    ["solstice|sunport"] = {
        wayshrines = { "Sunport Wayshrine" },
        shrineHint = "6 stalls in Sunport harbor market by shrine",
    },
    ["solstice|sunport - refuge"] = {
        wayshrines = { "Sunport Wayshrine" },
        shrineHint = "Sunport Outlaws Refuge entrance near city docks",
    },
    ["southern elsweyr|senchal"] = {
        wayshrines = { "Senchal Wayshrine" },
        houses = { { names = { "Lucky Cat Landing" }, outsideFaster = false, sprintHint = "Senchal shrine is right in town; Lucky Cat is 0g backup" } },
        shrineHint = "6 stalls arranged around Senchal central plaza",
    },
    ["southern elsweyr|senchal - refuge"] = {
        wayshrines = { "Senchal Wayshrine" },
        houses = { { names = { "Lucky Cat Landing" }, outsideFaster = false, sprintHint = "Senchal shrine -> E docks Outlaws Refuge grate" } },
        shrineHint = "Senchal Outlaws Refuge entrance on E waterfront",
    },
    ["stonefalls|davon's watch"] = {
        wayshrines = { "Davon's Watch Wayshrine" },
        shrineHint = "Tanur Llervu stands inside Davon's Watch plaza",
    },
    ["stonefalls|davon's watch - refuge"] = {
        wayshrines = { "Davon's Watch Wayshrine" },
        shrineHint = "Davon's Watch Refuge grate near SE city wall",
    },
    ["stonefalls|ebonheart"] = {
        wayshrines = { "Ebonheart Wayshrine" },
        houses = { { names = { "The Ebony Flask Inn Room" }, outsideFaster = true, sprintHint = "Ebony Flask Outside -> 5 Ebonheart stalls right outside!" } },
        shrineHint = "5 stalls stand steps S of Ebonheart Wayshrine",
    },
    ["stonefalls|kragenmoor"] = {
        wayshrines = { "Kragenmoor Wayshrine" },
        houses = { { names = { "Kragenhome" }, outsideFaster = true, sprintHint = "Kragenhome Outside -> Ma'jidid is right down the steps!" } },
        shrineHint = "Ma'jidid stands N of Kragenmoor Wayshrine",
    },
    ["stormhaven|firebrand keep"] = {
        wayshrines = { "Firebrand Keep Wayshrine" },
        shrineHint = "Dromash stands right outside Firebrand Keep shrine",
    },
    ["stormhaven|koeglin village"] = {
        wayshrines = { "Koeglin Village Wayshrine" },
        shrineHint = "Aniama stands beside Koeglin Village Wayshrine",
    },
    ["stormhaven|wayrest"] = {
        wayshrines = { "Wayrest Wayshrine" },
        houses = { { names = { "Gardner House" }, outsideFaster = false, sprintHint = "Wayrest shrine is right by the 7 trader stalls" } },
        shrineHint = "7 stalls surround Wayrest Wayshrine courtyard",
    },
    ["stormhaven|wayrest - refuge"] = {
        wayshrines = { "Wayrest Wayshrine" },
        shrineHint = "Wayrest Outlaws Refuge hatch down S canal steps",
    },
    ["stros m'kai|port hunding"] = {
        wayshrines = { "Port Hunding Wayshrine" },
        shrineHint = "Makmargo stands in Port Hunding square W of shrine",
    },
    ["summerset|alinor"] = {
        wayshrines = { "Alinor Wayshrine" },
        houses = {
            { names = { "Golden Gryphon Garret" }, outsideFaster = true, sprintHint = "Golden Gryphon Garret Outside -> sprint W to 6 stalls!" },
            { names = { "Alinor Crest Townhouse" }, outsideFaster = false, sprintHint = "Alinor Wayshrine is closer; Alinor Crest is 0g backup" },
        },
        shrineHint = "6 stalls stand just across bridge W of Alinor shrine",
    },
    ["summerset|alinor-refuge"] = {
        wayshrines = { "Alinor Wayshrine" },
        houses = { { names = { "Golden Gryphon Garret" }, outsideFaster = true, sprintHint = "Golden Gryphon Garret Outside -> W lower Refuge arch" } },
        shrineHint = "Alinor Outlaws Refuge entrance beneath W ramp",
    },
    ["summerset|lillandril"] = {
        wayshrines = { "Lillandril Wayshrine" },
        shrineHint = "3 stalls in Lillandril center N of shrine",
    },
    ["summerset|shimmerene"] = {
        wayshrines = { "Shimmerene Wayshrine" },
        shrineHint = "3 stalls right outside Shimmerene Wayshrine",
    },
    ["telvanni peninsula|necrom"] = {
        wayshrines = { "Necrom Wayshrine" },
        houses = {
            { names = { "Journey's End Lodgings" }, outsideFaster = true, sprintHint = "Journey's End Lodgings Outside -> Necrom 6 stalls!" },
            { names = { "Emissary's Enclave" }, outsideFaster = false, sprintHint = "Necrom Wayshrine is closer; Emissary's Enclave is 0g backup" },
        },
        shrineHint = "6 stalls along Necrom market concourse",
    },
    ["telvanni peninsula|necrom - refuge"] = {
        wayshrines = { "Necrom Wayshrine" },
        houses = { { names = { "Journey's End Lodgings" }, outsideFaster = true, sprintHint = "Journey's End Lodgings Outside -> SW to Necrom Refuge" } },
        shrineHint = "Necrom Outlaws Refuge entrance in SW lower district",
    },
    ["the reach|markarth"] = {
        wayshrines = { "Markarth Wayshrine" },
        houses = { { names = { "Stone Eagle Aerie" }, outsideFaster = false, sprintHint = "Markarth shrine sits right beside the 6 trader stalls" } },
        shrineHint = "6 stalls clustered N/W of Markarth Wayshrine",
    },
    ["the reach|markarth - refuge"] = {
        wayshrines = { "Markarth Wayshrine" },
        shrineHint = "Markarth Outlaws Refuge behind waterfall lower terrace",
    },
    ["the rift|nimalten"] = {
        wayshrines = { "Nimalten Wayshrine" },
        houses = { { names = { "Autumn's-Gate" }, outsideFaster = true, sprintHint = "Autumn's-Gate Outside -> Atheval is right by the road!" } },
        shrineHint = "Atheval stands steps from Nimalten Wayshrine",
    },
    ["the rift|riften"] = {
        wayshrines = { "Skald's Retreat Wayshrine", "Riften Wayshrine" },
        houses = { { names = { "Old Mistveil Manor" }, outsideFaster = false, sprintHint = "Skald's Retreat shrine drops right by Riften's 5 stalls; Mistveil is 0g backup" } },
        shrineHint = "5 stalls right outside N/W Riften gate beside Skald's Retreat Wayshrine",
    },
    ["the rift|riften - refuge"] = {
        wayshrines = { "Riften Wayshrine", "Skald's Retreat Wayshrine" },
        houses = { { names = { "Old Mistveil Manor" }, outsideFaster = false, sprintHint = "Riften shrine -> lower canal Outlaws Refuge grate" } },
        shrineHint = "Riften Outlaws Refuge entrance down canal steps",
    },
    ["the rift|shor's stone"] = {
        wayshrines = { "Fallowstone Hall Wayshrine", "Shor's Stone Wayshrine", "Northwind Mine Wayshrine" },
        shrineHint = "From Fallowstone Hall Wayshrine -> sprint E into Shor's Stone (Adainji)",
    },
    ["vvardenfell|balmora"] = {
        wayshrines = { "Balmora Wayshrine" },
        houses = { { names = { "Ald Velothi Harbor House" }, outsideFaster = false, sprintHint = "Balmora shrine -> S down hill to 3 stalls" } },
        shrineHint = "3 stalls in Balmora central market S of shrine",
    },
    ["vvardenfell|sadrith mora"] = {
        wayshrines = { "Sadrith Mora Wayshrine" },
        houses = { { names = { "Tel Galen" }, outsideFaster = false, sprintHint = "Sadrith Mora shrine is closer to 3 town stalls" } },
        shrineHint = "3 stalls in Sadrith Mora courtyard W of shrine",
    },
    ["vvardenfell|vivec city"] = {
        wayshrines = { "Vivec City Wayshrine", "Vivec Temple Wayshrine" },
        houses = { { names = { "Saint Delyn Penthouse" }, outsideFaster = true, sprintHint = "Saint Delyn Penthouse Outside -> drop N right onto 6 stalls!" } },
        shrineHint = "6 stalls beside Vivec City crafting/bank plaza",
    },
    ["vvardenfell|vivec city - refuge"] = {
        wayshrines = { "Vivec City Wayshrine", "Vivec Temple Wayshrine" },
        houses = { { names = { "Saint Delyn Penthouse" }, outsideFaster = true, sprintHint = "Saint Delyn Penthouse Outside -> drop to canal Refuge grate" } },
        shrineHint = "Vivec Outlaws Refuge grate beneath crafting plaza canal",
    },
    ["west weald|skingrad"] = {
        wayshrines = { "Skingrad City Wayshrine", "Skingrad Wayshrine" },
        houses = { { names = { "Rosewine Retreat" }, outsideFaster = true, sprintHint = "Rosewine Retreat Outside -> straight into Skingrad 6 stalls!" } },
        shrineHint = "6 stalls along Skingrad central market square",
    },
    ["west weald|skingrad - refuge"] = {
        wayshrines = { "Skingrad City Wayshrine", "Skingrad Wayshrine" },
        houses = { { names = { "Rosewine Retreat" }, outsideFaster = true, sprintHint = "Rosewine Retreat Outside -> S alley into Skingrad Refuge" } },
        shrineHint = "Skingrad Outlaws Refuge entrance in S alley",
    },
    ["western skyrim|dragon bridge"] = {
        wayshrines = { "Dragon Bridge Wayshrine" },
        shrineHint = "Wita stands right beside Dragon Bridge Wayshrine",
    },
    ["western skyrim|solitude"] = {
        wayshrines = { "Solitude Wayshrine" },
        houses = {
            { names = { "Snowmelt Suite" }, outsideFaster = true, sprintHint = "Snowmelt Suite Outside -> sprint straight to 5 Solitude stalls!" },
            { names = { "Proudspire Manor" }, outsideFaster = false, sprintHint = "Solitude Wayshrine is closer; Proudspire is 0g backup" },
        },
        shrineHint = "5 stalls along Solitude main promenade",
    },
    ["western skyrim|solitude - refuge"] = {
        wayshrines = { "Solitude Wayshrine" },
        houses = { { names = { "Snowmelt Suite", "Proudspire Manor" }, outsideFaster = true, sprintHint = "Exit -> descend to Solitude docks Outlaws Refuge" } },
        shrineHint = "Solitude Outlaws Refuge entrance down by docks",
    },
    ["wrothgar|morkul stronghold"] = {
        wayshrines = { "Morkul Plain Wayshrine", "Icy Shore Wayshrine" },
        houses = { { names = { "Forgemaster's Falls", "Forgemaster Falls" }, outsideFaster = true, sprintHint = "Forgemaster's Falls Outside -> sprint NW 6s directly into Morkul's 4 stalls!" } },
        shrineHint = "From Morkul Plain Wayshrine -> cross bridge NE uphill to 4 stalls",
    },
    ["wrothgar|orsinium"] = {
        wayshrines = { "Orsinium Wayshrine", "Merchant's Gate Wayshrine", "Shatul Wayshrine" },
        shrineHint = "6 stalls line Orsinium central market square (Orsinium Wayshrine #1 -> Merchant's Gate fallback)",
    },
    ["wrothgar|orsinium - refuge"] = {
        wayshrines = { "Orsinium Wayshrine", "Merchant's Gate Wayshrine", "Shatul Wayshrine" },
        shrineHint = "Orsinium Outlaws Refuge grate by SW lower bridge",
    },
}

FR.speedrunFilter = "LIKELY" -- "LIKELY", "VACANT", "VACATED", "ALL"
FR.speedrunSearchQuery = ""
FR.speedrunList = {}
FR.speedrunTargetHubKey = nil

--[[ =========================================================================
     TRAVEL CACHE & MULTI-MODAL TELEPORT ENGINE
========================================================================= ]]--

FR._travelCache = {
    builtAt = 0,
    housesByNorm = {},
    housesByZoneNorm = {},
    shrinesByNorm = {},
    playersBuiltAt = 0,
    playersByZoneNorm = {},
}

local function BuildOwnedHousesCache(cache)
    cache.housesByNorm = {}
    cache.housesByZoneNorm = {}

    local function RegisterHouseByCollectible(houseId, collId)
        if not houseId or houseId == 0 or not collId or collId == 0 then return false end

        local unlocked = IsCollectibleUnlocked and IsCollectibleUnlocked(collId) or false
        if not unlocked then return true end

        local rawName = GetCollectibleName and GetCollectibleName(collId) or ""
        local cleanName = CleanEsoStr(rawName)
        if cleanName == "" then return true end

        local normName = NormKey(cleanName)
        local zoneId = (GetHouseFoundInZoneId and GetHouseFoundInZoneId(houseId)) or 0
        if zoneId == 0 and GetHouseZoneId then
            local interiorZoneId = GetHouseZoneId(houseId) or 0
            if interiorZoneId > 0 and GetParentZoneId then
                zoneId = GetParentZoneId(interiorZoneId) or 0
            end
        end
        local zoneName = (zoneId and zoneId > 0 and GetZoneNameById) and CleanEsoStr(GetZoneNameById(zoneId) or "") or ""
        local zoneNorm = NormKey(zoneName)

        local rec = {
            houseId = houseId,
            collectibleId = collId,
            name = cleanName,
            normName = normName,
            zoneId = zoneId,
            zoneName = zoneName,
            zoneNorm = zoneNorm,
        }
        cache.housesByNorm[normName] = rec
        if zoneNorm ~= "" then
            if not cache.housesByZoneNorm[zoneNorm] then
                cache.housesByZoneNorm[zoneNorm] = {}
            end
            table.insert(cache.housesByZoneNorm[zoneNorm], rec)
        end
        return true
    end

    if GetTotalCollectiblesByCategoryType and GetCollectibleIdFromType and GetCollectibleReferenceId and COLLECTIBLE_CATEGORY_TYPE_HOUSE then
        local total = GetTotalCollectiblesByCategoryType(COLLECTIBLE_CATEGORY_TYPE_HOUSE) or 0
        for idx = 1, total do
            local collId = GetCollectibleIdFromType(COLLECTIBLE_CATEGORY_TYPE_HOUSE, idx)
            if collId and collId > 0 then
                local houseId = GetCollectibleReferenceId(collId)
                RegisterHouseByCollectible(houseId, collId)
            end
        end
    elseif GetCollectibleIdForHouse then
        for houseId = 1, 250 do
            local collId = GetCollectibleIdForHouse(houseId)
            RegisterHouseByCollectible(houseId, collId)
        end
    end
end

local function BuildWayshrineCache(cache)
    cache.shrinesByNorm = {}
    cache.shrineList = {}
    if not GetNumFastTravelNodes or not GetFastTravelNodeInfo then return end

    local total = GetNumFastTravelNodes() or 0
    for nodeIndex = 1, total do
        local known, name, _, _, _, _, poiType, _, linkedCollectibleIsLocked = GetFastTravelNodeInfo(nodeIndex)
        if name and name ~= "" and (not POI_TYPE_WAYSHRINE or poiType == POI_TYPE_WAYSHRINE) then
            local cleanName = CleanEsoStr(name)
            local normName = NormKey(cleanName)
            local rec = {
                nodeIndex = nodeIndex,
                known = (known == true) and (linkedCollectibleIsLocked ~= true),
                name = cleanName,
                normName = normName,
            }
            if not cache.shrinesByNorm[normName] or (rec.known and not cache.shrinesByNorm[normName].known) then
                cache.shrinesByNorm[normName] = rec
            end
            table.insert(cache.shrineList, rec)
        end
    end
end

local function BuildOnlineZonePlayersCache(cache)
    local now = GetTimeStamp and GetTimeStamp() or 0
    if (now - (cache.playersBuiltAt or 0)) < 8 and cache.playersByZoneNorm then
        return
    end
    cache.playersBuiltAt = now
    cache.playersByZoneNorm = {}

    local myAccount = string.lower(GetDisplayName and GetDisplayName() or "")
    local seenByZone = {}

    local function AddCandidate(displayName, rawZone, sourceKind, priority)
        if not displayName or displayName == "" then return end
        local lowerName = string.lower(displayName)
        if lowerName == myAccount then return end
        local zNorm = NormKey(rawZone or "")
        if zNorm == "" then return end
        local zSeen = seenByZone[zNorm]
        if not zSeen then
            zSeen = {}
            seenByZone[zNorm] = zSeen
            cache.playersByZoneNorm[zNorm] = {}
        end
        if zSeen[lowerName] then return end
        zSeen[lowerName] = true
        table.insert(cache.playersByZoneNorm[zNorm], {
            displayName = displayName,
            zoneName = CleanEsoStr(rawZone or ""),
            playerType = sourceKind,
            priority = priority,
        })
    end

    -- 1. Group members (uses JumpToGroupMember — never JumpToGroupLeader)
    if GetGroupSize and IsUnitOnline and GetUnitDisplayName and GetUnitZone then
        local gSize = GetGroupSize() or 0
        for i = 1, gSize do
            local tag = "group" .. tostring(i)
            if IsUnitOnline(tag) then
                local acct = GetUnitDisplayName(tag)
                local zName = GetUnitZone(tag)
                AddCandidate(acct, zName, "group", 1)
            end
        end
    end

    -- 2. Friends list
    if GetNumFriends and GetFriendInfo and GetFriendCharacterInfo then
        local numF = GetNumFriends() or 0
        for i = 1, numF do
            local displayName, _, playerStatus = GetFriendInfo(i)
            if displayName and playerStatus ~= PLAYER_STATUS_OFFLINE then
                local hasChar, _, zoneName = GetFriendCharacterInfo(i)
                if hasChar and zoneName and zoneName ~= "" then
                    AddCandidate(displayName, zoneName, "friend", 2)
                end
            end
        end
    end

    -- 3. Guild rosters (all 5 guilds)
    if GetNumGuilds and GetGuildId and GetNumGuildMembers and GetGuildMemberInfo and GetGuildMemberCharacterInfo then
        local numG = GetNumGuilds() or 0
        for g = 1, numG do
            local gId = GetGuildId(g)
            local numM = GetNumGuildMembers(gId) or 0
            for m = 1, numM do
                local displayName, _, _, playerStatus = GetGuildMemberInfo(gId, m)
                if displayName and playerStatus ~= PLAYER_STATUS_OFFLINE then
                    local hasChar, _, zoneName = GetGuildMemberCharacterInfo(gId, m)
                    if hasChar and zoneName and zoneName ~= "" then
                        AddCandidate(displayName, zoneName, "guild", 3)
                    end
                end
            end
        end
    end
end

function FR:RefreshTravelCaches(forceFull)
    local now = GetTimeStamp and GetTimeStamp() or 0
    local cache = self._travelCache
    if forceFull or (now - (cache.builtAt or 0)) >= 30 then
        cache.builtAt = now
        BuildOwnedHousesCache(cache)
        BuildWayshrineCache(cache)
    end
    BuildOnlineZonePlayersCache(cache)
    return cache
end

local function MatchOwnedHouse(cache, routeHouses, zoneAliases)
    local fasterHouse = nil
    local backupHouse = nil
    local tipHouseName = nil

    if type(routeHouses) == "table" then
        for i = 1, #routeHouses do
            local hSpec = routeHouses[i]
            if hSpec and type(hSpec.names) == "table" then
                if not tipHouseName and hSpec.outsideFaster and hSpec.names[1] then
                    tipHouseName = hSpec.names[1]
                end
                for j = 1, #hSpec.names do
                    local candidateNorm = NormKey(hSpec.names[j])
                    local owned = cache.housesByNorm[candidateNorm]
                    if not owned and #candidateNorm >= 6 then
                        for normK, rec in pairs(cache.housesByNorm) do
                            if string.find(normK, candidateNorm, 1, true) then
                                owned = rec
                                break
                            end
                        end
                    end
                    if owned then
                        local resolved = {
                            kind = "house_out",
                            houseId = owned.houseId,
                            name = owned.name,
                            label = string.format("|c59E08A[Home]|r %s (Out)", owned.name),
                            shortLabel = string.format("%s [Out]", owned.name),
                            cost = 0,
                            outsideFaster = hSpec.outsideFaster == true,
                            hint = hSpec.sprintHint or ("Exit outside -> head into city"),
                        }
                        if hSpec.outsideFaster then
                            if not fasterHouse then fasterHouse = resolved end
                        else
                            if not backupHouse then backupHouse = resolved end
                        end
                        break
                    end
                end
            end
        end
    end

    -- Fallback: any owned house located in the same ESO zone
    if not backupHouse and type(zoneAliases) == "table" then
        for i = 1, #zoneAliases do
            local zNorm = NormKey(zoneAliases[i])
            local list = cache.housesByZoneNorm[zNorm]
            if list and list[1] then
                local owned = list[1]
                backupHouse = {
                    kind = "house_out",
                    houseId = owned.houseId,
                    name = owned.name,
                    label = string.format("|c00FFCC[Home]|r %s (Out)", owned.name),
                    shortLabel = string.format("%s [Out]", owned.name),
                    cost = 0,
                    outsideFaster = false,
                    hint = "Zone house fallback (0g) -> ride to stalls",
                }
                break
            end
        end
    end

    return fasterHouse, backupHouse, tipHouseName
end

local function MatchWayshrines(cache, route)
    if not route or type(route.wayshrines) ~= "table" then return {}, nil end
    local knownList = {}
    local seenNodes = {}
    local firstAny = nil

    for i = 1, #route.wayshrines do
        local wTarget = NormKey(route.wayshrines[i])
        local matched = cache.shrinesByNorm[wTarget]
        if not matched then
            for j = 1, #(cache.shrineList or {}) do
                local s = cache.shrineList[j]
                if string.find(s.normName, wTarget, 1, true) then
                    matched = s
                    break
                end
            end
        end
        if matched then
            if not firstAny then firstAny = matched end
            if matched.known and not seenNodes[matched.nodeIndex] then
                seenNodes[matched.nodeIndex] = true
                table.insert(knownList, matched)
            end
        end
    end
    return knownList, firstAny
end

function FR:PinPreferredHubPort(hubKey, method, cityName)
    if not self.savedVars or not hubKey or not method or method.kind == "locked" then return false end
    self.savedVars.preferredHubPorts = self.savedVars.preferredHubPorts or {}
    self.savedVars.preferredHubPorts[hubKey] = {
        kind = method.kind,
        name = method.name or method.displayName or method.shortLabel or "",
        houseId = method.houseId,
        nodeIndex = method.nodeIndex,
        playerType = method.playerType,
    }
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("preferred_port") end
    self.PrintChat(string.format("|cFFD700★ Pinned Preferred Port|r for |c00FFCC%s|r -> |cFFFFFF%s|r",
        cityName or hubKey, method.shortLabel or method.name or method.displayName or "Port"))
    if self.CollectSpeedrunData then self:CollectSpeedrunData() end
    if self.CollectBidTrailData then self:CollectBidTrailData() end
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then
        self:UpdateWayfinderHUD(true)
    elseif self.UpdateSpeedrunHUD then
        self:UpdateSpeedrunHUD(true)
    end
    return true
end

function FR:ClearPreferredHubPort(hubKey, cityName)
    if not self.savedVars or not self.savedVars.preferredHubPorts or not hubKey then return false end
    if not self.savedVars.preferredHubPorts[hubKey] then return false end
    self.savedVars.preferredHubPorts[hubKey] = nil
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("preferred_port_clear") end
    self.PrintChat(string.format("|cCCCCCCCleared pinned port override for %s (using default priority).|r", cityName or hubKey))
    if self.CollectSpeedrunData then self:CollectSpeedrunData() end
    if self.CollectBidTrailData then self:CollectBidTrailData() end
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() then
        self:UpdateBidsUI()
    end
    if self.UpdateWayfinderHUD then
        self:UpdateWayfinderHUD(true)
    elseif self.UpdateSpeedrunHUD then
        self:UpdateSpeedrunHUD(true)
    end
    return true
end

function FR:GetKioskWorldCoord(traderName)
    if not traderName or traderName == "" then return nil end
    local svCoords = self.savedVars and self.savedVars.kioskWorldCoords
    if svCoords and svCoords[traderName] then
        return svCoords[traderName]
    end
    local staticCoords = self.STATIC_KIOSK_WORLD_COORDS
    if staticCoords and staticCoords[traderName] then
        return staticCoords[traderName]
    end
    return nil
end

local function MatchOnlinePlayer(cache, zoneAliases)
    if type(zoneAliases) ~= "table" then return nil end
    local best = nil
    for i = 1, #zoneAliases do
        local zNorm = NormKey(zoneAliases[i])
        local players = cache.playersByZoneNorm[zNorm]
        if players and players[1] then
            for j = 1, #players do
                local p = players[j]
                if not best or (p.priority or 9) < (best.priority or 9) then
                    best = p
                end
            end
        end
    end
    return best
end

function FR:ResolveBestHubTeleport(hub, prebuiltCache)
    if not hub then return nil, {} end
    local cache = prebuiltCache or self:RefreshTravelCaches(false)
    local route = self.HUB_SPEEDRUN_ROUTES[hub.hubKey]
    local zoneAliases = self.ZONE_ESO_ALIASES[string.upper(hub.zone or "")] or { hub.zone or "" }

    local fasterHouse, backupHouse, tipHouseName = MatchOwnedHouse(cache, route and route.houses, zoneAliases)
    local knownShrines, anyShrine = MatchWayshrines(cache, route)
    local onlinePlayer = MatchOnlinePlayer(cache, zoneAliases)

    local atShrine = (GetInteractionType and INTERACTION_FAST_TRAVEL and GetInteractionType() == INTERACTION_FAST_TRAVEL) or false
    local recallCost = 0
    if not atShrine and GetRecallCost then
        recallCost = tonumber(GetRecallCost()) or 0
    end
    local currentMoney = GetCurrentMoney and (tonumber(GetCurrentMoney()) or 0) or nil
    local canAffordShrine = (recallCost <= 0) or (currentMoney == nil) or (currentMoney >= recallCost)

    local shrineMethods = {}
    for _, ks in ipairs(knownShrines) do
        local m = {
            kind = "wayshrine",
            nodeIndex = ks.nodeIndex,
            name = ks.name,
            label = string.format("|cFFD700[Shrine]|r %s", ks.name),
            shortLabel = ks.name,
            cost = recallCost,
            hint = (route and route.shrineHint) or "Sprint from wayshrine to stalls",
        }
        if not canAffordShrine then
            m.insufficientGold = true
            m.label = string.format("|cFF5555[Shrine - %sg]|r %s", ZO_LocalizeDecimalNumber(recallCost), ks.name)
        end
        table.insert(shrineMethods, m)
    end

    local playerMethod = nil
    if onlinePlayer then
        playerMethod = {
            kind = "player",
            playerType = onlinePlayer.playerType,
            displayName = onlinePlayer.displayName,
            label = string.format("|c00FFCC[Player]|r %s", onlinePlayer.displayName),
            shortLabel = string.format("Port -> %s", onlinePlayer.displayName),
            cost = 0,
            hint = string.format("Free port to %s (%s) in %s", onlinePlayer.displayName, onlinePlayer.playerType, onlinePlayer.zoneName or hub.zone),
        }
    end

    local methods = {}
    if fasterHouse then table.insert(methods, fasterHouse) end
    if canAffordShrine then
        for _, sm in ipairs(shrineMethods) do table.insert(methods, sm) end
    end
    if backupHouse then table.insert(methods, backupHouse) end
    if playerMethod then table.insert(methods, playerMethod) end
    if not canAffordShrine then
        for _, sm in ipairs(shrineMethods) do table.insert(methods, sm) end
    end

    -- Apply user-pinned Preferred Port override for this hub if available and unlocked
    local pinned = hub.hubKey and self.savedVars and self.savedVars.preferredHubPorts and self.savedVars.preferredHubPorts[hub.hubKey]
    if type(pinned) == "table" and #methods > 0 then
        local pinNorm = NormKey(pinned.name or "")
        local pinnedIdx = nil
        for i, m in ipairs(methods) do
            if m.kind == pinned.kind then
                if (pinned.kind == "house_out" and pinned.houseId and m.houseId == pinned.houseId)
                    or (pinned.kind == "wayshrine" and pinned.nodeIndex and m.nodeIndex == pinned.nodeIndex)
                    or (pinNorm ~= "" and NormKey(m.name or m.displayName or "") == pinNorm)
                then
                    pinnedIdx = i
                    break
                end
            end
        end
        if pinnedIdx then
            local chosen = table.remove(methods, pinnedIdx)
            chosen.isPinned = true
            chosen.label = "|cFFD700★|r " .. (chosen.label or chosen.shortLabel or "Pinned")
            table.insert(methods, 1, chosen)
        end
    end

    local primary = methods[1]
    if not primary then
        local lockedShrineName = (anyShrine and anyShrine.name) or (route and route.wayshrines and route.wayshrines[1]) or (hub.city .. " Wayshrine")
        primary = {
            kind = "locked",
            name = lockedShrineName,
            label = string.format("|c888888[Locked]|r %s", lockedShrineName),
            shortLabel = "Locked (No Port)",
            cost = 0,
            hint = "Wayshrine locked on this char & no owned house/online player in zone.",
        }
    end

    local tipNote = nil
    if not fasterHouse and tipHouseName then
        tipNote = string.format("Shortcut tip: Own %s [Outside] for faster 0g jump.", tipHouseName)
    end

    return primary, methods, tipNote
end

local TELEPORT_LOCK_MONITOR = "FissalRelay_TeleportLockMonitor"

function FR:ClearTeleportInFlightLock()
    self._teleportInFlightUntilMs = 0
    EVENT_MANAGER:UnregisterForUpdate(TELEPORT_LOCK_MONITOR)
end

function FR:ExecuteHubTeleport(hub, chosenMethod)
    if not hub then return false end
    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
    if self._teleportInFlightUntilMs and nowMs < self._teleportInFlightUntilMs then
        return false
    end

    if IsUnitInCombat and IsUnitInCombat("player") then
        self.PrintChat("|cFF5555Cannot fast-travel while in combat!|r")
        return false
    end
    if IsUnitDead and IsUnitDead("player") then
        self.PrintChat("|cFF5555Cannot fast-travel while dead!|r")
        return false
    end
    if IsPlayerMoving and IsPlayerMoving() then
        self.PrintChat("|cFFAA00Stand still briefly to initiate fast-travel!|r")
        return false
    end
    if CanLeaveCurrentLocationViaTeleport and not CanLeaveCurrentLocationViaTeleport() then
        self.PrintChat("|cFFAA00Cannot fast-travel from your current location (e.g. Cyrodiil/Battleground/instance).|r")
        return false
    end

    local primary, methods = self:ResolveBestHubTeleport(hub)
    local method = chosenMethod or primary
    if not method or method.kind == "locked" then
        self.PrintChat(string.format("|cFFAA00No unlocked port available for %s (%s).|r", hub.city or "?", hub.zone or "?"))
        return false
    end

    if method.kind == "house_out" and CanJumpToHouseFromCurrentLocation and not CanJumpToHouseFromCurrentLocation() then
        local fallback = nil
        if not chosenMethod and type(methods) == "table" then
            for i = 1, #methods do
                local m = methods[i]
                if m and m.kind ~= "house_out" and m.kind ~= "locked" and not m.insufficientGold then
                    fallback = m
                    break
                end
            end
        end
        if fallback then
            method = fallback
        else
            self.PrintChat("|cFFAA00Cannot jump to player housing from your current location.|r")
            return false
        end
    end

    -- Pre-validate gold before engaging single-flight lock or closing NPC chatter
    local liveCost = 0
    if method.kind == "wayshrine" then
        local atShrine = (GetInteractionType and INTERACTION_FAST_TRAVEL and GetInteractionType() == INTERACTION_FAST_TRAVEL) or false
        liveCost = (not atShrine and GetRecallCost) and (tonumber(GetRecallCost()) or 0) or 0
        local money = GetCurrentMoney and (tonumber(GetCurrentMoney()) or 0) or nil
        if method.insufficientGold or (liveCost > 0 and money ~= nil and money < liveCost) then
            local needed = liveCost > 0 and liveCost or (tonumber(method.cost) or 0)
            self.PrintChat(string.format("|cFFAA00Not enough gold to recall to %s (%sg needed). Walk to a wayshrine for free travel or right-click for a 0g port.|r",
                method.name or "Wayshrine", ZO_LocalizeDecimalNumber(needed)))
            return false
        end
        if not FastTravelToNode then return false end
    elseif method.kind == "house_out" then
        if not RequestJumpToHouse then return false end
    elseif method.kind ~= "player" then
        return false
    end

    -- Engage 4.5s single-flight teleport lock (released early on zone arrival, combat, or player movement)
    self._teleportInFlightUntilMs = nowMs + 4500
    EVENT_MANAGER:UnregisterForUpdate(TELEPORT_LOCK_MONITOR)
    EVENT_MANAGER:RegisterForUpdate(TELEPORT_LOCK_MONITOR, 400, function()
        local curMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
        if not self._teleportInFlightUntilMs or curMs >= self._teleportInFlightUntilMs then
            self:ClearTeleportInFlightLock()
            return
        end
        if (IsPlayerMoving and IsPlayerMoving()) or (IsUnitInCombat and IsUnitInCombat("player")) then
            self:ClearTeleportInFlightLock()
        end
    end)

    local function DispatchTeleportCall()
        if IsUnitInCombat and IsUnitInCombat("player") then
            self:ClearTeleportInFlightLock()
            return
        end
        if method.kind == "house_out" then
            self.PrintChat(string.format("Speedrun Teleport -> |c59E08A%s [Outside]|r for |c00FFCC%s|r (%s)",
                method.name or "House", hub.city or "?", method.hint or ""))
            RequestJumpToHouse(method.houseId, true)
        elseif method.kind == "wayshrine" then
            local costTxt = (liveCost > 0) and (ZO_LocalizeDecimalNumber(liveCost) .. "g") or "Free"
            self.PrintChat(string.format("Speedrun Teleport -> |cFFD700%s|r (%s) for |c00FFCC%s|r",
                method.name or "Wayshrine", costTxt, hub.city or "?"))
            FastTravelToNode(method.nodeIndex)
        elseif method.kind == "player" then
            local jumped = false
            if method.playerType == "group" and JumpToGroupMember then
                JumpToGroupMember(method.displayName)
                jumped = true
            elseif method.playerType == "friend" and JumpToFriend then
                JumpToFriend(method.displayName)
                jumped = true
            elseif JumpToGuildMember then
                JumpToGuildMember(method.displayName)
                jumped = true
            end
            if not jumped then
                self:ClearTeleportInFlightLock()
                return
            end
            self.PrintChat(string.format("Speedrun Teleport -> |c00FFCC%s|r (%s in %s) for |c00FFCC%s|r",
                method.displayName, method.playerType or "guild", hub.zone or "?", hub.city or "?"))
        end
    end

    -- Cleanly exit active NPC chatter / kiosk dialogue before dispatching recall (250ms breather)
    local curInteraction = GetInteractionType and GetInteractionType() or INTERACTION_NONE
    local isNonShrineInteraction = (curInteraction ~= nil)
        and (curInteraction ~= INTERACTION_NONE)
        and (not INTERACTION_FAST_TRAVEL or curInteraction ~= INTERACTION_FAST_TRAVEL)

    if isNonShrineInteraction then
        if EndInteraction then
            pcall(EndInteraction, curInteraction)
            if INTERACTION_CONVERSATION and curInteraction ~= INTERACTION_CONVERSATION then
                pcall(EndInteraction, INTERACTION_CONVERSATION)
            end
        end
        if SCENE_MANAGER and SCENE_MANAGER.ShowBaseScene then
            pcall(function() SCENE_MANAGER:ShowBaseScene() end)
        end
        zo_callLater(DispatchTeleportCall, 250)
    else
        DispatchTeleportCall()
    end

    if self.PlayFissalSound then self.PlayFissalSound() end
    self.speedrunTargetHubKey = hub.hubKey
    self._speedrunPortPendingHubKey = hub.hubKey
    self._speedrunArrivedHubKey = nil

    if SCENE_MANAGER and SCENE_MANAGER.Hide then
        pcall(function() SCENE_MANAGER:Hide("worldMap") end)
    end
    if self.consoleWindow and not self.consoleWindow:IsHidden() then
        if self.ToggleConsole then
            self:ToggleConsole(false)
        else
            self.consoleWindow:SetHidden(true)
        end
    end
    if self.ShowSpeedrunHUD then
        self:ShowSpeedrunHUD()
    end
    return true
end

--[[ =========================================================================
     SCAN-FIRST OPEN-SPOT SCORING & CHECKLIST ENGINE
========================================================================= ]]--

function FR:GetSpeedrunMode()
    local mode = self.savedVars and self.savedVars.settings and self.savedVars.settings.speedrunMode
    if mode == "hire" then
        return "hire"
    end
    return "recon"
end

function FR:IsSpeedrunReconMode()
    return self:GetSpeedrunMode() == "recon"
end

function FR:ToggleSpeedrunMode(forceMode)
    if not self.savedVars then return "recon" end
    if not self.savedVars.settings then self.savedVars.settings = {} end
    local cur = self:GetSpeedrunMode()
    local nxt = (forceMode == "recon" or forceMode == "hire") and forceMode or ((cur == "recon") and "hire" or "recon")
    self.savedVars.settings.speedrunMode = nxt
    self._speedrunGpsLastState = nil
    self._wayfinderGpsLastState = nil

    if nxt == "recon" then
        self.PrintChat("|c00FFCCFlip Speedrun Mode -> DATA RECON:|r Logs confirmed empty spots for our database, guides 3D trail across remaining unscouted stalls, & auto-advances when a hub is fully scouted.")
    else
        self.PrintChat("|cFFD700Flip Speedrun Mode -> HIRE / CLAIM:|r Pins confirmed open stalls to #1, holds 3D beacon on open trader, & pauses auto-port so you can hire.")
    end

    self:CollectSpeedrunData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "speedrun" then
        self:UpdateBidsUI()
    end
    if self.UpdateSpeedrunHUD then self:UpdateSpeedrunHUD(true) end
    return nxt
end

function FR:EnsureSpeedrunState()
    if not self.savedVars then return nil end
    local curWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(GetTimeStamp()) or 0
    if not self.savedVars.speedrun or self.savedVars.speedrun.weekStart ~= curWeekStart then
        self.savedVars.speedrun = {
            weekStart = curWeekStart,
            checkedHubs = {},
        }
    end
    if not self.savedVars.speedrun.checkedHubs then
        self.savedVars.speedrun.checkedHubs = {}
    end
    return self.savedVars.speedrun, curWeekStart
end

function FR:GetMissingKioskGuilds()
    local missing = {}
    local totalTracked = 0
    if not GetNumGuilds then return missing, totalTracked end

    for i = 1, GetNumGuilds() do
        local gId = GetGuildId(i)
        if gId and gId > 0 then
            local canBid = (not DoesPlayerHaveGuildPermission) or DoesPlayerHaveGuildPermission(gId, GUILD_PERMISSION_GUILD_KIOSK_BID)
            local isRedfur = self.IsRedfurGuild and self:IsRedfurGuild(gId)
            if isRedfur or canBid then
                totalTracked = totalTracked + 1
                local ownedKiosk = GetGuildOwnedKioskInfo and GetGuildOwnedKioskInfo(gId) or nil
                if not ownedKiosk or ownedKiosk == "" then
                    table.insert(missing, {
                        guildId = gId,
                        guildName = GetGuildName and GetGuildName(gId) or ("Guild " .. tostring(gId)),
                    })
                end
            end
        end
    end
    return missing, totalTracked
end

function FR:CollectSpeedrunData()
    local srState, curWeekStart = self:EnsureSpeedrunState()
    local checkedHubs = srState and srState.checkedHubs or {}

    local masterCache = self.EnsureReconMasterCache and self:EnsureReconMasterCache() or { rows = {}, verifiedThisWeekCount = 0 }
    local masterRows = masterCache.rows or {}
    local verifiedWeekCount = masterCache.verifiedThisWeekCount or 0

    -- Index current-week confirmed guild owners (single-kiosk-per-guild invariant)
    local curWeekGuildToTrader = {}
    local curWeekGuildIdToTrader = {}
    for i = 1, #masterRows do
        local k = masterRows[i]
        if k.isCurrentWeek and not k.isOpen then
            local gLower = string.lower(k.guildName or "")
            if gLower ~= "" and gLower ~= "available trader kiosk" and gLower ~= "unverified" then
                curWeekGuildToTrader[gLower] = k.trader
            end
            if k.guildId and tonumber(k.guildId) > 0 and tonumber(k.guildId) ~= 536021 then
                curWeekGuildIdToTrader[tonumber(k.guildId)] = k.trader
            end
        end
    end

    local probedWeekMap = {}
    if self.savedVars and self.savedVars.probedGuildsWeek and self.savedVars.probedGuildsWeek.weekStart == curWeekStart then
        probedWeekMap = self.savedVars.probedGuildsWeek.probed or {}
    end

    local localKiosks = (self.savedVars and self.savedVars.kiosks) or {}
    local isReconMode = self:IsSpeedrunReconMode()
    local filt = self.speedrunFilter or "LIKELY"
    local vacSummary = self.GetCurrentWeekVacancySummary and self:GetCurrentWeekVacancySummary() or nil
    local vacByTrader = (vacSummary and vacSummary.byTrader) or {}

    local hubsMap = {}
    local vacantTotal = 0
    local vacatedTotal = 0
    local candidateTotal = 0
    local unverifiedTotal = 0
    local entrenchedHiddenStalls = 0
    local entrenchedHiddenHubs = 0
    local claimedVacancyTotal = vacSummary and vacSummary.claimedCount or 0
    local postFlipTotalLogged = vacSummary and vacSummary.totalLogged or 0

    for i = 1, #masterRows do
        local k = masterRows[i]
        local tName = k.trader
        local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[tName]) or {}
        local zone = dirInfo.zone or k.zone or "TAMRIEL"
        local city = dirInfo.city or k.city or "Tamriel"
        local isOutlaw = (dirInfo.isOutlaw == true) or (k._isOutlaw == true)
        local hubKey = string.lower(zone) .. "|" .. string.lower(city)

        if not hubsMap[hubKey] then
            hubsMap[hubKey] = {
                hubKey = hubKey,
                zone = zone,
                city = city,
                isOutlaw = isOutlaw,
                totalStalls = 0,
                ownedStalls = 0,
                vacantStalls = 0,
                claimedVacancyStalls = 0,
                unverifiedStalls = 0,
                vacatedStalls = 0,
                candidates = {},
                unverifiedCandidates = {},
                vacantCandidates = {},
                claimedCandidates = {},
                allTraders = {},
                bestScore = -999,
                hubScore = 0,
                checked = checkedHubs[hubKey] == true,
            }
        end
        local hub = hubsMap[hubKey]
        hub.totalStalls = hub.totalStalls + 1

        local rIntel = (self.KioskResetIntel and self.KioskResetIntel[tName]) or {}
        local sIntel = (self.STATIC_KIOSK_INTEL and self.STATIC_KIOSK_INTEL[tName]) or {}
        local churn = tonumber(rIntel.churn) or tonumber(sIntel.churn) or 0.25
        local vacHist = tonumber(rIntel.vac) or tonumber(sIntel.vac) or 0
        local pres = tonumber(rIntel.pres) or tonumber(sIntel.pres) or 50
        local tier = rIntel.tier or sIntel.tier or (isOutlaw and "outlaw_refuge" or "minor_town")
        local priorGuild = rIntel.pg or ""
        local priorGuildId = tonumber(rIntel.pgId) or 0
        local priorTenure = tonumber(rIntel.pt) or 0

        if priorGuild == "" and localKiosks[tName] then
            local locObs = localKiosks[tName]
            local lTs = tonumber(locObs.timestamp) or 0
            if lTs > 0 and lTs < curWeekStart and lTs >= (curWeekStart - 10 * 86400) then
                local gL = string.lower(locObs.guildName or "")
                if gL ~= "" and gL ~= "vacant" and gL ~= "none" and gL ~= "available trader kiosk" then
                    priorGuild = locObs.guildName
                    priorGuildId = tonumber(locObs.guildId) or 0
                end
            end
        end

        local traderEntry = {
            trader = tName,
            priorGuild = priorGuild,
            priorGuildId = priorGuildId,
            priorTenure = priorTenure,
            churn = churn,
            vacHist = vacHist,
            pres = pres,
            tier = tier,
            isConfirmedOpen = false,
            isConfirmedOwned = false,
            isVacated = false,
            score = 0,
            reasonTag = "",
            reasonDetail = "",
            currentGuild = k.guildName,
        }

        local vacRec = vacByTrader[tName]
        local wasClaimedPostFlip = (vacRec and vacRec.status == "claimed")

        if k.isCurrentWeek and k.isOpen then
            traderEntry.isConfirmedOpen = true
            traderEntry.score = 1000 + math.floor(churn * 20)
            traderEntry.reasonTag = isReconMode and "|c59E08A* LOGGED EMPTY|r" or "|c59E08A* CONFIRMED OPEN|r"
            traderEntry.reasonDetail = (priorGuild ~= "")
                and string.format("Confirmed empty post-flip (Prior: %s)", priorGuild)
                or "Confirmed Vacant / Empty post-flip!"
            hub.vacantStalls = hub.vacantStalls + 1
            vacantTotal = vacantTotal + 1
            table.insert(hub.vacantCandidates, traderEntry)
            if (not isReconMode) or filt == "VACANT" or filt == "ALL" then
                candidateTotal = candidateTotal + 1
                table.insert(hub.candidates, traderEntry)
            end
        elseif k.isCurrentWeek and not k.isOpen then
            traderEntry.isConfirmedOwned = true
            traderEntry.wasClaimedPostFlip = wasClaimedPostFlip
            if wasClaimedPostFlip then
                hub.claimedVacancyStalls = hub.claimedVacancyStalls + 1
                traderEntry.score = 800
                traderEntry.reasonTag = "|cFF9900⚑ Claimed Empty|r"
                traderEntry.reasonDetail = string.format("Was empty -> claimed by %s (lost bids!)", k.guildName or "Guild")
                table.insert(hub.claimedCandidates, traderEntry)
            else
                traderEntry.score = -1000
                traderEntry.reasonTag = "|c888888Owned|r"
                traderEntry.reasonDetail = string.format("Owned by %s", k.guildName or "Guild")
            end
            hub.ownedStalls = hub.ownedStalls + 1
        else
            hub.unverifiedStalls = hub.unverifiedStalls + 1
            unverifiedTotal = unverifiedTotal + 1
            candidateTotal = candidateTotal + 1
            local score = math.floor(churn * 60)
                + math.min(35, vacHist * 5)
                + math.max(0, math.floor((100 - pres) * 0.45))
            if priorTenure == 1 then
                score = score + 15
            end

            -- Tier 2: Live scan vacated-stall deduction
            local pgLower = string.lower(priorGuild)
            local movedTo = (priorGuildId > 0 and curWeekGuildIdToTrader[priorGuildId])
                or (pgLower ~= "" and curWeekGuildToTrader[pgLower])
                or nil

            if movedTo and movedTo ~= tName then
                score = score + 180
                traderEntry.isVacated = true
                traderEntry.reasonTag = "|cFF9900! Holder Moved|r"
                traderEntry.reasonDetail = string.format("%s moved to %s", priorGuild, movedTo)
                hub.vacatedStalls = hub.vacatedStalls + 1
                vacatedTotal = vacatedTotal + 1
            elseif priorGuildId > 0 then
                local probeVal = tonumber(probedWeekMap[priorGuildId]) or 0
                local cachedAttr = DoesGuildDataHaveInitializedAttributes and GUILD_META_DATA_ATTRIBUTE_KIOSK
                    and DoesGuildDataHaveInitializedAttributes(priorGuildId, GUILD_META_DATA_ATTRIBUTE_KIOSK)
                local gNameAttr = GetGuildNameAttribute and GetGuildNameAttribute(priorGuildId) or ""
                if cachedAttr and gNameAttr ~= "" and probeVal > 0 and not curWeekGuildIdToTrader[priorGuildId] then
                    local kAttr = GetGuildKioskAttribute and GetGuildKioskAttribute(priorGuildId) or ""
                    local defAttr = GetString and SI_GUILD_FINDER_GUILD_INFO_DEFAULT_ATTRIBUTE_VALUE and GetString(SI_GUILD_FINDER_GUILD_INFO_DEFAULT_ATTRIBUTE_VALUE) or ""
                    if kAttr == "" or (defAttr ~= "" and kAttr == defAttr) then
                        score = score + 150
                        traderEntry.isVacated = true
                        traderEntry.reasonTag = "|cFF9900! Holder Empty|r"
                        traderEntry.reasonDetail = string.format("%s listed in Guild Finder with no kiosk this week", priorGuild ~= "" and priorGuild or gNameAttr)
                        hub.vacatedStalls = hub.vacatedStalls + 1
                        vacatedTotal = vacatedTotal + 1
                    end
                end
            end

            if not traderEntry.isVacated then
                if verifiedWeekCount >= 120 then
                    if tier == "rural_outpost" or tier == "starter_island" or tier == "outlaw_refuge" or tier == "minor_town" then
                        score = score + 45
                    elseif pres >= 90 then
                        score = score - 45
                    end
                end

                if vacHist >= 3 then
                    traderEntry.reasonTag = string.format("|cFFD700%dx Past Open|r", vacHist)
                elseif churn >= 0.48 then
                    traderEntry.reasonTag = string.format("|c00FFCC%d%% Churn|r", math.floor(churn * 100))
                elseif priorTenure == 1 then
                    traderEntry.reasonTag = string.format("|cE6C387 1-Wk Temp|r")
                else
                    traderEntry.reasonTag = string.format("|cAAAAAA%d%% Churn|r", math.floor(churn * 100))
                end
                if priorGuild ~= "" then
                    traderEntry.reasonDetail = string.format("Prior: %s (%dwk) • %d%% churn", priorGuild, math.max(1, priorTenure), math.floor(churn * 100))
                else
                    traderEntry.reasonDetail = string.format("Historical %d%% churn • %dx past open", math.floor(churn * 100), vacHist)
                end
            end

            local isEntrenched = (not traderEntry.isVacated)
                and (vacHist == 0)
                and (churn < 0.30)
                and (priorTenure >= 3)
                and (pres >= 75)
            traderEntry.isEntrenched = isEntrenched
            traderEntry.score = score
            table.insert(hub.unverifiedCandidates, traderEntry)
            if filt == "LIKELY" and isEntrenched then
                hub.entrenchedHiddenCount = (hub.entrenchedHiddenCount or 0) + 1
                entrenchedHiddenStalls = entrenchedHiddenStalls + 1
                candidateTotal = math.max(0, candidateTotal - 1)
            elseif filt ~= "VACANT" then
                table.insert(hub.candidates, traderEntry)
            end
        end

        table.insert(hub.allTraders, traderEntry)
    end

    local hideRefuges = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrunHideRefuges ~= false)
    local searchQ = string.lower(tostring(self.speedrunSearchQuery or "")):gsub("^%s+", ""):gsub("%s+$", "")

    -- Hoist travel cache refresh ONCE per CollectSpeedrunData() instead of calling it 113x inside the hub loop
    local travelCache = self:RefreshTravelCaches(false)

    local out = {}
    for _, hub in pairs(hubsMap) do
        if filt == "VACANT" and #hub.candidates == 0 and #hub.claimedCandidates > 0 then
            for cIdx = 1, #hub.claimedCandidates do
                table.insert(hub.candidates, hub.claimedCandidates[cIdx])
            end
        end

        table.sort(hub.candidates, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return a.trader < b.trader
        end)
        table.sort(hub.unverifiedCandidates, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return a.trader < b.trader
        end)

        if #hub.candidates > 0 then
            local s1 = hub.candidates[1].score
            local restSum = 0
            for c = 2, #hub.candidates do
                restSum = restSum + math.max(0, hub.candidates[c].score)
            end
            hub.bestScore = s1
            local openBonus = ((not isReconMode or filt == "VACANT") and hub.vacantStalls > 0) and 200 or 0
            hub.hubScore = math.floor(s1 + (0.35 * restSum)) + openBonus
            hub.topReasonTag = hub.candidates[1].reasonTag
            hub.topReasonDetail = hub.candidates[1].reasonDetail
        elseif hub.vacantStalls > 0 then
            hub.bestScore = -500
            hub.hubScore = -500
            hub.topReasonTag = "|c59E08A✓ Empty Logged|r"
            hub.topReasonDetail = string.format("All stalls scouted (%d confirmed empty logged).", hub.vacantStalls)
        elseif hub.claimedVacancyStalls > 0 then
            hub.bestScore = -600
            hub.hubScore = -600
            hub.topReasonTag = "|cFF9900⚑ Claimed Empty|r"
            hub.topReasonDetail = string.format("%d post-flip empty stall(s) claimed by guilds.", hub.claimedVacancyStalls)
        else
            hub.bestScore = -1000
            hub.hubScore = -1000
            hub.topReasonTag = "|c666666All Owned|r"
            hub.topReasonDetail = "All stalls at this hub are confirmed owned this week."
        end

        local previewPool = (#hub.candidates > 0 and hub.candidates) or (#hub.vacantCandidates > 0 and hub.vacantCandidates) or hub.claimedCandidates
        local namesList = {}
        for c = 1, math.min(4, #previewPool) do
            table.insert(namesList, previewPool[c].trader)
        end
        if #previewPool > 4 then
            table.insert(namesList, "+" .. tostring(#previewPool - 4))
        end
        hub.candidatePreview = table.concat(namesList, ", ")

        local passFilter = true
        if hideRefuges and hub.isOutlaw and hub.vacantStalls == 0 and hub.claimedVacancyStalls == 0 then
            -- In Data Recon mode, still hide refuges only when speedrunHideRefuges is enabled
            passFilter = false
        end
        if passFilter then
            if filt == "VACANT" then
                passFilter = (hub.vacantStalls > 0 or hub.claimedVacancyStalls > 0)
            elseif filt == "VACATED" then
                if isReconMode then
                    passFilter = (hub.unverifiedStalls > 0 and hub.vacatedStalls > 0)
                else
                    passFilter = (hub.vacantStalls > 0 or hub.vacatedStalls > 0)
                end
            elseif filt == "LIKELY" then
                passFilter = (#hub.candidates > 0)
                if not passFilter and (hub.entrenchedHiddenCount or 0) > 0 then
                    entrenchedHiddenHubs = entrenchedHiddenHubs + 1
                end
            end
        end

        if passFilter and searchQ ~= "" then
            local hayParts = { hub.city or "", hub.zone or "", hub.topReasonDetail or "" }
            for idx = 1, #hub.allTraders do
                table.insert(hayParts, hub.allTraders[idx].trader or "")
                table.insert(hayParts, hub.allTraders[idx].priorGuild or "")
            end
            local hay = string.lower(table.concat(hayParts, " "))
            passFilter = (string.find(hay, searchQ, 1, true) ~= nil)
        end

        if passFilter then
            local primaryMethod, altMethods, tipNote = self:ResolveBestHubTeleport(hub, travelCache)
            hub.teleport = primaryMethod
            hub.altMethods = altMethods
            hub.tipNote = tipNote
            table.insert(out, hub)
        end
    end

    table.sort(out, function(a, b)
        local aChk = a.checked and 1 or 0
        local bChk = b.checked and 1 or 0
        if aChk ~= bChk then return aChk < bChk end

        if (not isReconMode) or filt == "VACANT" then
            local aOpen = (a.vacantStalls > 0) and 1 or 0
            local bOpen = (b.vacantStalls > 0) and 1 or 0
            if aOpen ~= bOpen then return aOpen > bOpen end
        end

        if a.hubScore ~= b.hubScore then return a.hubScore > b.hubScore end
        if a.zone ~= b.zone then return a.zone < b.zone end
        return a.city < b.city
    end)

    for idx = 1, #out do
        out[idx].rank = idx
    end

    self.speedrunList = out
    self.speedrunStats = {
        verifiedWeekCount = verifiedWeekCount,
        vacantTotal = vacantTotal,
        claimedVacancyTotal = claimedVacancyTotal,
        postFlipTotalLogged = math.max(postFlipTotalLogged, vacantTotal + claimedVacancyTotal),
        vacatedTotal = vacatedTotal,
        candidateTotal = candidateTotal,
        unverifiedTotal = unverifiedTotal,
        entrenchedHiddenStalls = entrenchedHiddenStalls,
        entrenchedHiddenHubs = entrenchedHiddenHubs,
        hubCount = #out,
    }
    return out
end

local function PickNextSpeedrunHubWithSameZoneChain(self, excludeHubKey)
    if self.speedrunList == nil then
        self:CollectSpeedrunData()
    end
    local list = self.speedrunList or {}
    local firstEligible = nil
    local sameZoneBest = nil
    local chainEnabled = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrunSameZoneChain ~= false)
    local curZoneUpper = (chainEnabled and self.DetectCurrentCanonicalZone) and self:DetectCurrentCanonicalZone() or nil

    for i = 1, #list do
        local hub = list[i]
        if not hub.checked and #hub.candidates > 0 and hub.hubKey ~= excludeHubKey then
            if not firstEligible then
                firstEligible = hub
            end
            if curZoneUpper and not sameZoneBest and string.upper(hub.zone or "") == curZoneUpper then
                sameZoneBest = hub
            end
        end
    end

    if sameZoneBest and firstEligible and sameZoneBest ~= firstEligible then
        if self:IsSpeedrunReconMode() then
            -- Data Recon mode: always finish remaining unscouted hubs in current zone via cheap/instant same-zone chaining
            return sameZoneBest
        else
            -- Hire mode: keep confirmed-open or high-alert vacated Tier-1 hubs preemptive, otherwise chain same zone!
            local firstIsTier1Urgent = ((firstEligible.vacantStalls or 0) > 0) or ((firstEligible.bestScore or 0) >= 150)
            if not firstIsTier1Urgent then
                return sameZoneBest
            end
        end
    end

    return firstEligible
end

function FR:GetNextSpeedrunHub()
    return PickNextSpeedrunHubWithSameZoneChain(self, nil)
end

function FR:GetNextSpeedrunHubAfter(excludeHubKey)
    return PickNextSpeedrunHubWithSameZoneChain(self, excludeHubKey)
end

local function BuildLightweightDisplayHub(self, hubKey)
    if not hubKey or not self.EnsureReconMasterCache then return nil end
    local masterCache = self:EnsureReconMasterCache()
    local rows = masterCache and masterCache.rows or {}
    local isReconMode = self:IsSpeedrunReconMode()
    local filt = self.speedrunFilter or "LIKELY"
    local zone, city = nil, nil
    local totalStalls, ownedStalls, vacantStalls, unverifiedStalls = 0, 0, 0, 0
    local candidates = {}

    for i = 1, #rows do
        local row = rows[i]
        local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[row.trader]) or {}
        local rZone = dirInfo.zone or row.zone or "TAMRIEL"
        local rCity = dirInfo.city or row.city or "Tamriel"
        local rKey = string.lower(rZone) .. "|" .. string.lower(rCity)
        if rKey == hubKey then
            zone = zone or rZone
            city = city or rCity
            totalStalls = totalStalls + 1
            if row.isCurrentWeek and row.isOpen then
                vacantStalls = vacantStalls + 1
                if (not isReconMode) or filt == "VACANT" then
                    table.insert(candidates, {
                        trader = row.trader,
                        isConfirmedOpen = true,
                        reasonTag = isReconMode and "|c59E08A* LOGGED EMPTY|r" or "|c59E08A* CONFIRMED OPEN|r",
                        reasonDetail = "Confirmed Vacant / Empty post-flip!",
                        score = 1000,
                    })
                end
            elseif row.isCurrentWeek and not row.isOpen then
                ownedStalls = ownedStalls + 1
            else
                unverifiedStalls = unverifiedStalls + 1
                if filt ~= "VACANT" then
                    table.insert(candidates, {
                        trader = row.trader,
                        reasonTag = "|cAAAAAAUnverified|r",
                        reasonDetail = "Not yet verified this week",
                        score = 50,
                    })
                end
            end
        end
    end

    if totalStalls == 0 or #candidates == 0 then return nil end
    table.sort(candidates, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return (a.trader or "") < (b.trader or "")
    end)

    local namesList = {}
    for c = 1, math.min(4, #candidates) do
        table.insert(namesList, candidates[c].trader)
    end
    if #candidates > 4 then
        table.insert(namesList, "+" .. tostring(#candidates - 4))
    end

    local hub = {
        hubKey = hubKey,
        zone = zone or "TAMRIEL",
        city = city or "Tamriel",
        totalStalls = totalStalls,
        ownedStalls = ownedStalls,
        vacantStalls = vacantStalls,
        unverifiedStalls = unverifiedStalls,
        vacatedStalls = 0,
        candidates = candidates,
        candidatePreview = table.concat(namesList, ", "),
        topReasonTag = candidates[1].reasonTag,
        topReasonDetail = candidates[1].reasonDetail,
        rank = 0,
        checked = false,
    }
    local primaryMethod, altMethods, tipNote = self:ResolveBestHubTeleport(hub)
    hub.teleport = primaryMethod
    hub.altMethods = altMethods
    hub.tipNote = tipNote
    return hub
end

function FR:GetDisplaySpeedrunHub()
    if self.speedrunList == nil then
        self:CollectSpeedrunData()
    end

    local targetKey = self.speedrunTargetHubKey
    if targetKey then
        for i = 1, #(self.speedrunList or {}) do
            local hub = self.speedrunList[i]
            if hub.hubKey == targetKey then
                if not hub.checked and #hub.candidates > 0 then
                    return hub, true
                end
                self.speedrunTargetHubKey = nil
                self._speedrunPortPendingHubKey = nil
                self._speedrunArrivedHubKey = nil
                return self:GetNextSpeedrunHub(), false
            end
        end

        if self._speedrunArrivedHubKey == targetKey or self._speedrunPortPendingHubKey == targetKey then
            local srState = self:EnsureSpeedrunState()
            local isChecked = srState and srState.checkedHubs and srState.checkedHubs[targetKey]
            if not isChecked then
                local lightHub = BuildLightweightDisplayHub(self, targetKey)
                if lightHub then
                    return lightHub, true
                end
            end
        end

        self.speedrunTargetHubKey = nil
        self._speedrunPortPendingHubKey = nil
        self._speedrunArrivedHubKey = nil
    end

    return self:GetNextSpeedrunHub(), false
end

function FR:OnSpeedrunPlayerActivated(initial)
    if self.ClearTeleportInFlightLock then
        self:ClearTeleportInFlightLock()
    end
    if self._travelCache then
        self._travelCache.builtAt = 0
        self._travelCache.playersBuiltAt = 0
    end
    self._speedrunMapPinCache = nil
    if self._speedrunPortPendingHubKey and not initial then
        self._speedrunArrivedHubKey = self._speedrunPortPendingHubKey
        self._speedrunPortPendingHubKey = nil
        self._speedrunArrivedAt = GetTimeStamp and GetTimeStamp() or 0
    end
    if self.ResumeKioskSweepAfterZoning then
        zo_callLater(function()
            if self.ResumeKioskSweepAfterZoning then
                self:ResumeKioskSweepAfterZoning()
            end
            if self.EnsureCoopSpeedrunProbe then
                self:EnsureCoopSpeedrunProbe()
            end
        end, 2500)
    elseif self.EnsureCoopSpeedrunProbe then
        zo_callLater(function()
            if self.EnsureCoopSpeedrunProbe then
                self:EnsureCoopSpeedrunProbe()
            end
        end, 2500)
    end
    if self._speedrunHudEnabled then
        if self.RestoreSpeedrunHudVisibility then
            self:RestoreSpeedrunHudVisibility()
        elseif self.speedrunHud and self.UpdateSpeedrunHUD then
            self:UpdateSpeedrunHUD()
        end
        if self.StartSpeedrunGPSLoop then self:StartSpeedrunGPSLoop() end
    end
    if self.consoleWindow and not self.consoleWindow:IsHidden() and self.activeConsoleTab == 4 and self.bidsSubView == "speedrun" and self.UpdateBidsUI then
        self:UpdateBidsUI()
    end
end

function FR:ToggleHubChecked(hubKey, forceState)
    if not hubKey then return end
    local srState = self:EnsureSpeedrunState()
    if not srState then return end
    if forceState == nil then
        srState.checkedHubs[hubKey] = not srState.checkedHubs[hubKey]
    else
        srState.checkedHubs[hubKey] = (forceState == true) or nil
    end
    if not srState.checkedHubs[hubKey] then
        srState.checkedHubs[hubKey] = nil
    elseif self.speedrunTargetHubKey == hubKey then
        self.speedrunTargetHubKey = nil
        self._speedrunPortPendingHubKey = nil
        self._speedrunArrivedHubKey = nil
    end
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("speedrun_check") end
    self:CollectSpeedrunData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "speedrun" then
        self:UpdateBidsUI()
    end
    if self.UpdateSpeedrunHUD then self:UpdateSpeedrunHUD(true) end
end

function FR:ResetSpeedrunChecks()
    local srState = self:EnsureSpeedrunState()
    if not srState then return end
    srState.checkedHubs = {}
    self.speedrunTargetHubKey = nil
    self._speedrunPortPendingHubKey = nil
    self._speedrunArrivedHubKey = nil
    if self.MarkSavedVarsDirty then self:MarkSavedVarsDirty("speedrun_reset") end
    self:CollectSpeedrunData()
    if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "speedrun" then
        self:UpdateBidsUI()
    end
    if self.UpdateSpeedrunHUD then self:UpdateSpeedrunHUD(true) end
    self.PrintChat("Flip Speedrun checklist checks reset!")
end

function FR:PortNextSpeedrunStop()
    self:CollectSpeedrunData()
    local dispHub, isTarget = self:GetDisplaySpeedrunHub()
    if dispHub and isTarget and self._speedrunArrivedHubKey == dispHub.hubKey then
        local hadVacant = (dispHub.vacantStalls or 0) > 0
        local prevCity = dispHub.city or "Stop"
        self:ToggleHubChecked(dispHub.hubKey, true)
        if hadVacant then
            self.PrintChat(string.format("|c59E08ASpeedrun:|r Checked off %s (confirmed vacant stall remains flagged in Recon Vault & Vacant filter).", prevCity))
        end
        local nextHub = self:GetNextSpeedrunHub()
        if not nextHub then
            self.PrintChat("Flip Speedrun: Checklist complete! No remaining candidate stops match your current filter.")
            return true
        end
        return self:ExecuteHubTeleport(nextHub)
    end

    if not dispHub then
        local stats = self.speedrunStats or {}
        if self.speedrunFilter == "LIKELY" and (stats.entrenchedHiddenStalls or 0) > 0 then
            self.speedrunFilter = "ALL"
            self:CollectSpeedrunData()
            self.PrintChat(string.format("|c59E08ASwitched to Full Sweep (All Hubs):|r Revealing %d remaining entrenched stalls across Tamriel.", stats.entrenchedHiddenStalls))
            if self.UpdateBidsUI and self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "speedrun" then
                self:UpdateBidsUI()
            end
            if self.UpdateWayfinderHUD then self:UpdateWayfinderHUD(true) elseif self.UpdateSpeedrunHUD then self:UpdateSpeedrunHUD(true) end
            return true
        end
        self.PrintChat("Flip Speedrun: No remaining candidate stops match your current filter.")
        return false
    end
    return self:ExecuteHubTeleport(dispHub)
end

--[[ =========================================================================
     PASSIVE RETICLE / SWEEP AUTO-ADVANCE & VACANT ALERT HOOK
========================================================================= ]]--

local function SafeAddSpeedrunFragment(scene, fragment)
    if scene and fragment then
        if not scene.HasFragment or not scene:HasFragment(fragment) then
            scene:AddFragment(fragment)
        end
    end
end

local function SafeRemoveSpeedrunFragment(scene, fragment)
    if scene and fragment then
        if not scene.HasFragment or scene:HasFragment(fragment) then
            scene:RemoveFragment(fragment)
        end
    end
end

local function InspectHubVerificationCounts(self, checkHubKey)
    if not checkHubKey or not self.EnsureReconMasterCache then return 0, 0, 0, 0 end
    local masterCache = self:EnsureReconMasterCache() or { rows = {} }
    local masterRows = masterCache.rows or {}
    local totalCount, ownedCount, vacantCount, unverifiedCount = 0, 0, 0, 0
    for i = 1, #masterRows do
        local row = masterRows[i]
        local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[row.trader]) or {}
        local rZone = dirInfo.zone or row.zone or "TAMRIEL"
        local rCity = dirInfo.city or row.city or "Tamriel"
        local rHubKey = string.lower(rZone) .. "|" .. string.lower(rCity)
        if rHubKey == checkHubKey then
            totalCount = totalCount + 1
            if row.isCurrentWeek and row.isOpen then
                vacantCount = vacantCount + 1
            elseif row.isCurrentWeek and not row.isOpen then
                ownedCount = ownedCount + 1
            else
                unverifiedCount = unverifiedCount + 1
            end
        end
    end
    return totalCount, ownedCount, vacantCount, unverifiedCount
end

local function IsHubFullyVerifiedOwned(self, checkHubKey)
    local totalCount, ownedCount = InspectHubVerificationCounts(self, checkHubKey)
    return (totalCount > 0 and ownedCount == totalCount), totalCount
end

function FR:OnSpeedrunReconUpdated(resolved, guildName, isNewOrChanged, sourceTag)
    self._speedrunCache = nil
    if not resolved then return end

    local hubKey = string.lower(resolved.zone or "") .. "|" .. string.lower(resolved.city or "")
    local isVacant = (guildName == "Vacant")
    local isReconMode = self:IsSpeedrunReconMode()

    if isVacant and isNewOrChanged then
        if isReconMode then
            local priorName = self.LookupPriorWeekHolderForTrader and self:LookupPriorWeekHolderForTrader(resolved.trader) or ""
            local priorNote = (priorName and priorName ~= "") and string.format(" (Prior: %s)", priorName) or ""
            self.PrintChat(string.format(
                "|c59E08A★ EMPTY KIOSK LOGGED:|r |cFFD700%s|r in |c00FFCC%s (%s)|r%s — confirmed post-flip vacancy saved! (Sweeps will track who claims it)",
                resolved.trader or "?", resolved.city or "?", resolved.zone or "?", priorNote
            ))
            if PlaySound and SOUNDS and SOUNDS.POSITIVE_CLICK then
                pcall(PlaySound, SOUNDS.POSITIVE_CLICK)
            end
        else
            self.PrintChat(string.format("|c59E08A* VACANT TRADER DETECTED:|r |cFFD700%s|r in |c00FFCC%s (%s)|r — HIRE NOW!",
                resolved.trader or "?", resolved.city or "?", resolved.zone or "?"))
            if PlaySound and SOUNDS and SOUNDS.LEVEL_UP then
                pcall(PlaySound, SOUNDS.LEVEL_UP)
            end
        end
    end

    local activeDispHub = (self._speedrunHudEnabled and self.speedrunList and self.speedrunList[1]) or nil
    local activeTargetKey = self.speedrunTargetHubKey or (activeDispHub and activeDispHub.hubKey) or nil

    if activeTargetKey and activeTargetKey == hubKey and (isReconMode or not isVacant) then
        self._pendingSpeedrunAutoAdvanceHubKey = hubKey
        self._pendingSpeedrunAutoAdvanceCity = resolved.city or "?"
    elseif sourceTag == "Guild ID Probe" and not isVacant and self._speedrunHudEnabled then
        if not self._pendingCoopCheckHubs then self._pendingCoopCheckHubs = {} end
        self._pendingCoopCheckHubs[hubKey] = { city = resolved.city or "?", guildName = guildName or "?" }
    end

    local consoleVisible = self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "speedrun"
    local hudVisible = self.speedrunHud and not self.speedrunHud:IsHidden()
    if not consoleVisible and not hudVisible and not self._pendingSpeedrunAutoAdvanceHubKey and not self._pendingCoopCheckHubs then
        return
    end

    -- Debounce recon-driven refreshes to 200ms so Guild Finder sweeps never cause per-kiosk rebuild storms
    EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SpeedrunRefresh")
    EVENT_MANAGER:RegisterForUpdate("FissalRelay_SpeedrunRefresh", 200, function()
        EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SpeedrunRefresh")

        -- Auto-advance check against UNFILTERED EnsureReconMasterCache().rows (never filtered speedrunList)
        local checkHubKey = self._pendingSpeedrunAutoAdvanceHubKey
        local checkCity = self._pendingSpeedrunAutoAdvanceCity
        self._pendingSpeedrunAutoAdvanceHubKey = nil
        self._pendingSpeedrunAutoAdvanceCity = nil

        local coopChecks = self._pendingCoopCheckHubs
        self._pendingCoopCheckHubs = nil

        if coopChecks and self._speedrunHudEnabled then
            if not self._coopClearedHubs then self._coopClearedHubs = {} end
            local activePriorHubs = {}
            for _, h in ipairs(self.speedrunList or {}) do
                if not h.checked and #(h.candidates or {}) > 0 then
                    activePriorHubs[h.hubKey] = true
                end
            end
            for cHubKey, meta in pairs(coopChecks) do
                if not self._coopClearedHubs[cHubKey] and activePriorHubs[cHubKey] then
                    local allOwned = IsHubFullyVerifiedOwned(self, cHubKey)
                    if allOwned then
                        self._coopClearedHubs[cHubKey] = true
                        self._coopStopsCleared = (self._coopStopsCleared or 0) + 1
                        self.PrintChat(string.format("|c00FFCCCo-op Recon:|r Probed |cFFFFFF%s|r -> cleared |c59E08A%s|r (stop eliminated!)",
                            meta.guildName or "?", meta.city or "?"))
                    end
                end
            end
        end

        if checkHubKey then
            local srState = self:EnsureSpeedrunState()
            local alreadyChecked = srState and srState.checkedHubs and srState.checkedHubs[checkHubKey]
            if not alreadyChecked then
                local totalStalls, ownedStalls, vacantStalls, unverifiedStalls = InspectHubVerificationCounts(self, checkHubKey)
                local reconComplete = self:IsSpeedrunReconMode() and (totalStalls > 0 and unverifiedStalls == 0)
                local hireAllOwned = (not self:IsSpeedrunReconMode()) and (totalStalls > 0 and ownedStalls == totalStalls)
                if reconComplete then
                    self:ToggleHubChecked(checkHubKey, true)
                    local emptyTag = (vacantStalls > 0)
                        and string.format(" (|c59E08A%d empty logged|r)", vacantStalls)
                        or " (all owned)"
                    self.PrintChat(string.format("|c00FFCCSpeedrun Recon:|r All %d stall(s) in |cFFD700%s|r scouted%s -> advancing to next stop!",
                        totalStalls, checkCity or "?", emptyTag))
                    return
                elseif hireAllOwned and self.speedrunTargetHubKey == checkHubKey then
                    self:ToggleHubChecked(checkHubKey, true)
                    self.PrintChat(string.format("|c00FFCCSpeedrun:|r All stalls in |cFFD700%s|r verified owned -> advancing to next stop!", checkCity or "?"))
                    return
                end
            end
        end

        local isConsoleOpen = self.consoleWindow and not self.consoleWindow:IsHidden() and self.bidsSubView == "speedrun"
        local isHudOpen = self.speedrunHud and not self.speedrunHud:IsHidden()
        if isConsoleOpen or isHudOpen then
            self:CollectSpeedrunData()
            if isConsoleOpen and self.UpdateBidsUI then
                self:UpdateBidsUI()
            end
            if isHudOpen then
                self:UpdateSpeedrunHUD(true)
            end
        end
    end)
end

--[[ =========================================================================
     CO-OP LOOK-AHEAD PROBER & WAYSHRINE AUTO-PORT
========================================================================= ]]--

function FR:GetCoopProbeTargets()
    if self.speedrunList == nil or #self.speedrunList == 0 then
        self:CollectSpeedrunData()
    end
    local list = self.speedrunList or {}
    local rankByHub = {}
    for i = 1, #list do
        local h = list[i]
        if h and h.hubKey and not h.checked then
            rankByHub[h.hubKey] = h.rank or i
        end
    end
    local tailThreshold = (#list <= 8) and 4 or 6

    local masterCache = self.EnsureReconMasterCache and self:EnsureReconMasterCache() or { rows = {} }
    local masterRows = masterCache.rows or {}
    local curWeekStart = self.GetTuesdayTradeWeek and self:GetTuesdayTradeWeek(GetTimeStamp()) or 0
    local localKiosks = (self.savedVars and self.savedVars.kiosks) or {}

    local tailScores = {}
    local nearIds = {}

    for i = 1, #masterRows do
        local row = masterRows[i]
        if not row.isCurrentWeek then
            local tName = row.trader
            local dirInfo = (self.KIOSK_DIRECTORY and self.KIOSK_DIRECTORY[tName]) or {}
            local zone = dirInfo.zone or row.zone or "TAMRIEL"
            local city = dirInfo.city or row.city or "Tamriel"
            local isOutlaw = (dirInfo.isOutlaw == true) or (row._isOutlaw == true)
            local hubKey = string.lower(zone) .. "|" .. string.lower(city)

            local rIntel = (self.KioskResetIntel and self.KioskResetIntel[tName]) or {}
            local pgId = tonumber(rIntel.pgId) or 0
            if pgId <= 0 and localKiosks[tName] then
                local locObs = localKiosks[tName]
                local lTs = tonumber(locObs.timestamp) or 0
                if lTs > 0 and lTs < curWeekStart and lTs >= (curWeekStart - 10 * 86400) then
                    pgId = tonumber(locObs.guildId) or 0
                end
            end

            if pgId > 0 then
                if isOutlaw then
                    tailScores[pgId] = math.max(tailScores[pgId] or 0, 10000)
                else
                    local rank = rankByHub[hubKey]
                    if rank and rank >= tailThreshold then
                        local sc = 5000 + math.max(0, 1000 - rank)
                        tailScores[pgId] = math.max(tailScores[pgId] or 0, sc)
                    elseif not rank then
                        -- Hubs outside current filter (e.g. if Hide Refuges is active, non-listed unverified hubs)
                        tailScores[pgId] = math.max(tailScores[pgId] or 0, 4000)
                    else
                        nearIds[pgId] = true
                    end
                end
            end
        end
    end

    for gId in pairs(tailScores) do
        nearIds[gId] = nil
    end
    return tailScores, nearIds
end

function FR:EnsureCoopSpeedrunProbe()
    if not self._speedrunHudEnabled then return false end
    if (self.wayfinderMode or "speedrun") ~= "speedrun" then return false end
    if self.savedVars and self.savedVars.settings and self.savedVars.settings.speedrunCoopProbe == false then
        return false
    end
    if self.isBumping then return false end
    if IsUnitInCombat and IsUnitInCombat("player") then return false end
    local st = self.kioskSweepState
    if st and st.active then return false end
    if self.StartKioskSweep then
        self:StartKioskSweep({ silent = true, probeOnly = true, speedrunCoop = true })
        return true
    end
    return false
end

function FR:OnFastTravelInteractionStart(eventCode, currentNodeIndex)
    if self.speedrunHud and not self.speedrunHud:IsHidden() and self.UpdateSpeedrunHUD then
        self:UpdateSpeedrunHUD()
    end
    if not self._speedrunHudEnabled then return end
    if (self.wayfinderMode or "speedrun") ~= "speedrun" then return end
    if not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrunAutoPortOnShrine ~= true then
        return
    end
    if IsUnitInCombat and IsUnitInCombat("player") then return end
    if IsUnitDead and IsUnitDead("player") then return end

    local nowMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
    if self._lastAutoPortMs and (nowMs - self._lastAutoPortMs) < 3000 then
        return
    end

    zo_callLater(function()
        if not self._speedrunHudEnabled then return end
        if (self.wayfinderMode or "speedrun") ~= "speedrun" then return end
        if not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrunAutoPortOnShrine ~= true then
            return
        end
        if not GetInteractionType or not INTERACTION_FAST_TRAVEL or GetInteractionType() ~= INTERACTION_FAST_TRAVEL then
            return
        end
        if IsUnitInCombat and IsUnitInCombat("player") then return end
        if IsUnitDead and IsUnitDead("player") then return end

        self:CollectSpeedrunData()
        local dispHub, isTarget = self:GetDisplaySpeedrunHub()
        if not dispHub then
            self.PrintChat("|c59E08AAuto-Port:|r Checklist complete! No remaining stops match filter.")
            return
        end

        if isTarget and self._speedrunArrivedHubKey == dispHub.hubKey then
            if (not self:IsSpeedrunReconMode()) and (dispHub.vacantStalls or 0) > 0 then
                self.PrintChat(string.format("|c59E08AAuto-Port paused [Hire Mode]:|r Vacant stall flagged in |cFFD700%s|r — hire, switch to Recon mode, or click Mark Done!", dispHub.city or "?"))
                return
            end
            local nowSec = GetTimeStamp and GetTimeStamp() or 0
            if (nowSec - (self._speedrunArrivedAt or 0)) < 5 then
                return
            end
            self:ToggleHubChecked(dispHub.hubKey, true)
            dispHub = self:GetNextSpeedrunHub()
            if not dispHub then
                self.PrintChat("|c59E08AAuto-Port:|r Checklist complete! No remaining stops match filter.")
                return
            end
        end

        local primary = self:ResolveBestHubTeleport(dispHub)
        if not primary or primary.kind == "locked" then
            self.PrintChat(string.format("|cFFAA00Auto-Port:|r No unlocked route for %s (%s).", dispHub.city or "?", dispHub.zone or "?"))
            return
        end
        if primary.kind == "wayshrine" and currentNodeIndex and primary.nodeIndex == currentNodeIndex then
            self.PrintChat(string.format("|cFFAA00Auto-Port:|r Already at %s for %s!", primary.name or "wayshrine", dispHub.city or "stop"))
            return
        end

        self._lastAutoPortMs = GetGameTimeMilliseconds and GetGameTimeMilliseconds() or 0
        self:ExecuteHubTeleport(dispHub, primary)
    end, 150)
end

function FR:OnFastTravelInteractionEnd()
    if self._speedrunHudEnabled then
        if self.RestoreSpeedrunHudVisibility then
            self:RestoreSpeedrunHudVisibility()
            zo_callLater(function()
                if self._speedrunHudEnabled and self.RestoreSpeedrunHudVisibility then
                    self:RestoreSpeedrunHudVisibility()
                end
            end, 180)
        elseif self.speedrunHud and not self.speedrunHud:IsHidden() and self.UpdateSpeedrunHUD then
            self:UpdateSpeedrunHUD()
        end
    end
end

--[[ =========================================================================
     ESO-NATIVE GPS ARROW & 3D IN-WORLD GUIDANCE ENGINE
========================================================================= ]]--

local FENCE_PIN_ICON = "/esoui/art/icons/servicemappins/servicepin_fence.dds"
local THIEVES_PIN_ICON = "/esoui/art/icons/servicemappins/servicepin_thievesguild.dds"
local KIOSK_PIN_ICON = "/esoui/art/icons/servicemappins/servicepin_guildkiosk.dds"
local KIOSK_TIP_ICON = "/esoui/art/icons/servicetooltipicons/servicetooltipicon_guildkiosk.dds"

local function SanitizeMapPinTooltipName(raw)
    local s = CleanEsoStr(raw or "")
    s = s:gsub("|[cC]%x%x%x%x%x%x", ""):gsub("|[rR]", "")
    s = s:gsub("%s*%b()", "")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

function FR:ComputeSpeedrunBearing(dx, dy, playerHeading)
    local worldAngle = math.atan2(dx, dy)
    local relAngle = (-worldAngle) + (playerHeading or 0)
    while relAngle > math.pi do relAngle = relAngle - (2 * math.pi) end
    while relAngle < -math.pi do relAngle = relAngle + (2 * math.pi) end
    return worldAngle, relAngle
end

local function RefreshCurrentMapPinCache(self)
    local mapId = GetCurrentMapId and GetCurrentMapId() or 0
    if self._speedrunMapPinCache and self._speedrunMapPinCache.mapId == mapId then
        return self._speedrunMapPinCache
    end
    local cache = {
        mapId = mapId,
        refugePins = {},
        kioskByTrader = {},
        genericKioskPins = {},
    }
    if GetNumMapLocations and GetMapLocationIcon then
        local totalLoc = GetNumMapLocations() or 0
        for locIdx = 1, totalLoc do
            local icon, lx, ly = GetMapLocationIcon(locIdx)
            if lx and ly and lx > 0 and ly > 0 then
                local locName = GetMapLocationName and CleanEsoStr(GetMapLocationName(locIdx) or "") or ""
                local lowerLoc = string.lower(locName)
                if icon == FENCE_PIN_ICON or icon == THIEVES_PIN_ICON or string.find(lowerLoc, "outlaws refuge", 1, true) or string.find(lowerLoc, "thieves den", 1, true) then
                    table.insert(cache.refugePins, { name = locName, x = lx, y = ly })
                end
                local isKiosk = (icon == KIOSK_PIN_ICON)
                if GetNumMapLocationTooltipLines and GetMapLocationTooltipLineInfo and IsMapLocationTooltipLineVisible then
                    local numLines = GetNumMapLocationTooltipLines(locIdx) or 0
                    for lineIdx = 1, numLines do
                        if IsMapLocationTooltipLineVisible(locIdx, lineIdx) then
                            local tipIcon, tipText = GetMapLocationTooltipLineInfo(locIdx, lineIdx)
                            if tipIcon == KIOSK_TIP_ICON then
                                isKiosk = true
                                local cleanTrader = SanitizeMapPinTooltipName(tipText)
                                local res = (cleanTrader ~= "" and self.ResolveCanonicalKiosk) and self:ResolveCanonicalKiosk(cleanTrader) or nil
                                local keyName = (res and res.matchedDirectory and res.trader) or cleanTrader
                                if keyName ~= "" then
                                    cache.kioskByTrader[string.lower(keyName)] = { trader = keyName, x = lx, y = ly }
                                end
                            end
                        end
                    end
                end
                if isKiosk then
                    table.insert(cache.genericKioskPins, { name = locName, x = lx, y = ly })
                end
            end
        end
    end
    self._speedrunMapPinCache = cache
    return cache
end

local function IsPlayerInsideHubZoneOrRefuge(self, hub, curZoneId)
    if not hub then return false, false end
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0
    local hubKey = hub.hubKey or ((hub.zone or "") .. "|" .. (hub.city or ""))
    local zc = self._speedrunZoneMatchCache
    if zc
        and (curZoneId ~= 0 or curMapId ~= 0)
        and zc.zoneId == curZoneId
        and zc.mapId == curMapId
        and zc.hubKey == hubKey
    then
        return zc.inZone, zc.isInsideRefuge
    end

    local mapName = GetMapName and CleanEsoStr(GetMapName() or "") or ""
    local mapNorm = NormKey(mapName)
    local unitZone = GetUnitZone and CleanEsoStr(GetUnitZone("player") or "") or ""
    local unitZoneNorm = NormKey(unitZone)

    local mapContentDungeon = (GetMapContentType and MAP_CONTENT_DUNGEON and GetMapContentType() == MAP_CONTENT_DUNGEON) or false
    local isInsideRefuge = mapContentDungeon
        or (string.find(mapNorm, "refuge", 1, true) ~= nil)
        or (string.find(mapNorm, "thieves den", 1, true) ~= nil)

    local inZone = false
    if curZoneId and curZoneId > 0 then
        for _, cand in ipairs(hub.candidates or {}) do
            local wc = self:GetKioskWorldCoord(cand.trader)
            if wc and wc.z == curZoneId then
                inZone = true
                break
            end
        end
    end

    if not inZone then
        local hubBaseCity = string.lower(hub.city or ""):gsub("%s*%-*%s*refuge$", ""):gsub("%s*%-*%s*thieves den$", ""):gsub("^%s+", ""):gsub("%s+$", "")
        local cityNorm = NormKey(hubBaseCity)
        if cityNorm ~= "" and (string.find(mapNorm, cityNorm, 1, true) or string.find(unitZoneNorm, cityNorm, 1, true)) then
            inZone = true
        end
    end

    if not inZone then
        local aliases = self.ZONE_ESO_ALIASES and self.ZONE_ESO_ALIASES[string.upper(hub.zone or "")] or { hub.zone or "" }
        for _, al in ipairs(aliases) do
            local aNorm = NormKey(al)
            if aNorm ~= "" and (mapNorm == aNorm or unitZoneNorm == aNorm or string.find(mapNorm, aNorm, 1, true) or string.find(unitZoneNorm, aNorm, 1, true)) then
                inZone = true
                break
            end
        end
    end

    if curZoneId ~= 0 or curMapId ~= 0 then
        self._speedrunZoneMatchCache = {
            zoneId = curZoneId,
            mapId = curMapId,
            hubKey = hubKey,
            inZone = inZone,
            isInsideRefuge = isInsideRefuge,
        }
    end
    return inZone, isInsideRefuge
end

function FR:ResolveSpeedrunGpsTarget(hub)
    if not hub then return nil end
    local curZoneId, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        curZoneId, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    local px, py = 0, 0
    if GetMapPlayerPosition then
        px, py = GetMapPlayerPosition("player")
    end
    px = tonumber(px) or 0
    py = tonumber(py) or 0

    local inZone, isInsideRefuge = IsPlayerInsideHubZoneOrRefuge(self, hub, curZoneId)
    if not inZone then
        return { inZone = false, label = hub.city or "Out of Zone" }
    end

    local pinCache = RefreshCurrentMapPinCache(self)
    local candidates = hub.candidates or {}

    -- Priority 1: If target hub is an Outlaws Refuge and player is still overland outside, guide to closest Refuge door
    if hub.isOutlaw and not isInsideRefuge and #(pinCache.refugePins or {}) > 0 then
        local bestPin, bestDist = nil, 999
        for _, pin in ipairs(pinCache.refugePins) do
            local d = ((px - pin.x)^2 + (py - pin.y)^2)^0.5
            if d < bestDist then
                bestDist = d
                bestPin = pin
            end
        end
        if bestPin then
            return {
                inZone = true,
                mode = "2d",
                isRefugeDoor = true,
                label = "Refuge Door",
                tx = bestPin.x,
                ty = bestPin.y,
                px = px,
                py = py,
            }
        end
    end

    -- Priority 2: Exact learned / baked static 3D world coords in the current zone (meters + elevation + 3D world beacon)
    if curZoneId and curZoneId > 0 then
        local bestCand, bestWc, bestDistCm = nil, nil, 1e18
        for _, cand in ipairs(candidates) do
            local wc = self:GetKioskWorldCoord(cand.trader)
            if wc and wc.z == curZoneId and wc.wx and wc.wz then
                local dx = pwx - wc.wx
                local dz = pwz - wc.wz
                local dy = pwy - (wc.wy or pwy)
                local distSq = dx * dx + dy * dy + dz * dz
                if distSq < bestDistCm then
                    bestDistCm = distSq
                    bestCand = cand
                    bestWc = wc
                end
            end
        end
        if bestCand and bestWc then
            return {
                inZone = true,
                mode = "3d",
                label = bestCand.trader,
                isVacant = bestCand.isConfirmedOpen == true,
                wx = bestWc.wx,
                wy = bestWc.wy or pwy,
                wz = bestWc.wz,
                pwx = pwx,
                pwy = pwy,
                pwz = pwz,
                curZoneId = curZoneId,
            }
        end
    end

    -- Priority 3: Live native ESO map pins for any candidate stall on current map
    if pinCache.kioskByTrader then
        local bestCand, bestPin, bestDist = nil, nil, 999
        for _, cand in ipairs(candidates) do
            local pin = pinCache.kioskByTrader[string.lower(cand.trader or "")]
            if pin then
                local d = ((px - pin.x)^2 + (py - pin.y)^2)^0.5
                if d < bestDist then
                    bestDist = d
                    bestCand = cand
                    bestPin = pin
                end
            end
        end
        if bestPin then
            return {
                inZone = true,
                mode = "2d",
                label = (bestCand and bestCand.trader) or bestPin.trader,
                isVacant = bestCand and bestCand.isConfirmedOpen == true,
                tx = bestPin.x,
                ty = bestPin.y,
                px = px,
                py = py,
            }
        end
    end

    -- Priority 4: SavedVars / Static / Server KioskCoords 2D map coordinates (strictly mapId-guarded)
    local localKiosks = (self.savedVars and self.savedVars.kiosks) or {}
    local serverCoords = self.KioskCoords or {}
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0
    local bestCand, bestX, bestY, bestDist = nil, nil, nil, 999
    for _, cand in ipairs(candidates) do
        local wc = self:GetKioskWorldCoord(cand.trader)
        local sx, sy = 0, 0
        local allowSaved = true
        local wcMapId = wc and tonumber(wc.mapId) or 0
        if wc and wc.mx and wc.mx > 0 and wc.my and wc.my > 0 then
            if curMapId > 0 and wcMapId > 0 and wcMapId == curMapId then
                sx, sy = wc.mx, wc.my
            elseif curMapId == 0 and wcMapId == 0 then
                sx, sy = wc.mx, wc.my
            else
                -- Stall belongs to a different mapId (e.g. city sub-map vs overland) — never project mismatched 2D coords
                allowSaved = false
            end
        else
            local lk = localKiosks[cand.trader]
            local sc = serverCoords[cand.trader]
            sx = tonumber((lk and lk.x) or (sc and sc.x)) or 0
            sy = tonumber((lk and lk.y) or (sc and sc.y)) or 0
            if hub.isOutlaw and not isInsideRefuge then
                allowSaved = false
            end
        end
        if allowSaved and sx > 0 and sx <= 1 and sy > 0 and sy <= 1 then
            local d = ((px - sx)^2 + (py - sy)^2)^0.5
            if d < bestDist then
                bestDist = d
                bestCand = cand
                bestX = sx
                bestY = sy
            end
        end
    end
    if bestX and bestY then
        return {
            inZone = true,
            mode = "2d",
            label = (bestCand and bestCand.trader) or hub.city,
            isVacant = bestCand and bestCand.isConfirmedOpen == true,
            tx = bestX,
            ty = bestY,
            px = px,
            py = py,
        }
    end

    -- Priority 5: Any generic guild kiosk pin on current map
    if #(pinCache.genericKioskPins or {}) > 0 and (not hub.isOutlaw or isInsideRefuge) then
        local bestPin, bestDist = nil, 999
        for _, pin in ipairs(pinCache.genericKioskPins) do
            local d = ((px - pin.x)^2 + (py - pin.y)^2)^0.5
            if d < bestDist then
                bestDist = d
                bestPin = pin
            end
        end
        if bestPin then
            return {
                inZone = true,
                mode = "2d",
                label = (hub.city or "Town") .. " Stalls",
                tx = bestPin.x,
                ty = bestPin.y,
                px = px,
                py = py,
            }
        end
    end

    return { inZone = true, noCoords = true, label = "Scan Map/Zone" }
end

function FR:CreateSpeedrun3DNav()
    if self._speedrun3dNav or not WINDOW_MANAGER then return end
    local ok, container = pcall(function()
        local root = WINDOW_MANAGER:CreateTopLevelWindow("FissalRelay_Speedrun3DNav")
        root:SetDimensions(1, 1)
        root:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 0, 0)
        root:SetMouseEnabled(false)
        root:SetHidden(true)

        local arrow = WINDOW_MANAGER:CreateControl("$(parent)_Arrow", root, CT_TEXTURE)
        arrow:Create3DRenderSpace()
        arrow:SetTexture("EsoUI/Art/MapPins/UI-WorldMapPlayerPip.dds")
        arrow:Set3DLocalDimensions(0.95, 0.95)
        arrow:Set3DRenderSpaceUsesDepthBuffer(false)
        arrow:SetHidden(true)

        local beacon = WINDOW_MANAGER:CreateControl("$(parent)_Beacon", root, CT_TEXTURE)
        beacon:Create3DRenderSpace()
        beacon:SetTexture("EsoUI/Art/Compass/compass_waypoint.dds")
        beacon:Set3DLocalDimensions(1.15, 1.15)
        beacon:Set3DRenderSpaceUsesDepthBuffer(false)
        beacon:SetHidden(true)

        root.arrow = arrow
        root.beacon = beacon
        if ZO_SimpleSceneFragment then
            local frag = ZO_SimpleSceneFragment:New(root)
            self._speedrun3dFragment = frag
            if HUD_SCENE then HUD_SCENE:AddFragment(frag) end
            if HUD_UI_SCENE then HUD_UI_SCENE:AddFragment(frag) end
        end
        return root
    end)
    if ok then
        self._speedrun3dNav = container
    end
end

function FR:HideSpeedrun3DNav()
    local nav = self._speedrun3dNav
    if not nav then return end
    if nav.arrow then nav.arrow:SetHidden(true) end
    if nav.beacon then nav.beacon:SetHidden(true) end
    nav:SetHidden(true)
end

local function TruncateGpsLabel(str, maxLen)
    str = tostring(str or "")
    if #str <= maxLen then return str end
    return str:sub(1, math.max(1, maxLen - 2)) .. ".."
end

function FR:UpdateSpeedrunGPS()
    local hud = self.speedrunHud
    if not self._speedrunHudEnabled or not hud or hud:IsHidden() then
        self._speedrunGpsLastState = nil
        self:HideSpeedrun3DNav()
        return
    end

    local hub = self:GetDisplaySpeedrunHub()
    local curZoneId = 0
    if GetUnitRawWorldPosition then
        curZoneId = GetUnitRawWorldPosition("player") or 0
    elseif GetUnitWorldPosition then
        curZoneId = GetUnitWorldPosition("player") or 0
    end
    local curMapId = GetCurrentMapId and GetCurrentMapId() or 0
    local nx, ny = 0, 0
    if GetMapPlayerPosition then
        nx, ny = GetMapPlayerPosition("player")
    end
    nx = tonumber(nx) or 0
    ny = tonumber(ny) or 0
    local playerHeading = GetPlayerCameraHeading and GetPlayerCameraHeading() or 0
    local isMapShowing = (SCENE_MANAGER and SCENE_MANAGER.IsShowing and (SCENE_MANAGER:IsShowing("worldMap") or SCENE_MANAGER:IsShowing("gamepad_worldMap"))) == true
    local use3d = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrun3dNav ~= false)
    local isDead = (IsUnitDead and IsUnitDead("player")) == true
    local targetKey = hub and ((hub.hubKey or "") .. "|" .. (hub.city or "")) or "__none__"

    local prev = self._speedrunGpsLastState
    if prev
        and prev.hubKey == targetKey
        and prev.zoneId == curZoneId
        and prev.mapId == curMapId
        and prev.isMapShowing == isMapShowing
        and prev.use3d == use3d
        and prev.isDead == isDead
    then
        local dHeading = math.abs(playerHeading - prev.heading)
        if dHeading > math.pi then
            dHeading = math.abs(dHeading - (2 * math.pi))
        end
        if math.abs(nx - prev.nx) < 0.00005
            and math.abs(ny - prev.ny) < 0.00005
            and dHeading < 0.005
        then
            return
        end
    end
    self._speedrunGpsLastState = {
        hubKey = targetKey,
        zoneId = curZoneId,
        mapId = curMapId,
        nx = nx,
        ny = ny,
        heading = playerHeading,
        isMapShowing = isMapShowing,
        use3d = use3d,
        isDead = isDead,
    }

    local target = self:ResolveSpeedrunGpsTarget(hub)

    if not hub or not target or not target.inZone or target.noCoords then
        if hud.gpsArrow then
            hud.gpsArrow:SetTextureRotation(0, 0.5, 0.5)
            hud.gpsArrow:SetColor(0.35, 0.38, 0.44, 0.45)
        end
        if hud.gpsDistLbl then
            hud.gpsDistLbl:SetText((target and target.noCoords) and "NO COORD" or "--")
        end
        if hud.gpsTargetLbl then
            hud.gpsTargetLbl:SetText((not hub and "Complete") or (target and target.inZone and "Walk/Map" or "Off-Zone"))
        end
        self:HideSpeedrun3DNav()
        return
    end

    local worldAngle, relAngle = 0, 0
    local distText = "--"
    local r, g, b = 1.0, 0.82, 0.20

    if target.mode == "3d" then
        local dx = (target.pwx or 0) - (target.wx or 0)
        local dz = (target.pwz or 0) - (target.wz or 0)
        local dy = (target.wy or 0) - (target.pwy or 0)
        local distM = ((dx * dx + dz * dz) ^ 0.5) / 100
        local vertM = math.floor(math.abs(dy) / 100 + 0.5)
        local vertTag = ""
        if vertM >= 2 then
            vertTag = (dy > 0) and string.format(" ^%dm", vertM) or string.format(" v%dm", vertM)
        end
        distText = string.format("%dm%s", math.floor(distM + 0.5), vertTag)
        worldAngle, relAngle = self:ComputeSpeedrunBearing(dx, dz, playerHeading)
    else
        local dx = (target.px or 0) - (target.tx or 0)
        local dy = (target.py or 0) - (target.ty or 0)
        local distPct = ((dx * dx + dy * dy) ^ 0.5) * 100
        distText = string.format("%.1f%%", distPct)
        worldAngle, relAngle = self:ComputeSpeedrunBearing(dx, dy, playerHeading)
    end

    local absRel = math.abs(relAngle)
    if absRel < 0.35 then
        r, g, b = 0.25, 1.0, 0.55
    elseif absRel > 1.85 then
        r, g, b = 1.0, 0.40, 0.25
    end
    if target.isVacant then
        r, g, b = 0.30, 1.0, 0.55
    end

    if hud.gpsArrow then
        hud.gpsArrow:SetTextureRotation(-relAngle, 0.5, 0.5)
        hud.gpsArrow:SetColor(r, g, b, 1.0)
    end
    if hud.gpsDistLbl then
        hud.gpsDistLbl:SetText(distText)
        hud.gpsDistLbl:SetColor(r, g, b, 1.0)
    end
    if hud.gpsTargetLbl then
        local prefix = target.isRefugeDoor and "> " or ""
        hud.gpsTargetLbl:SetText(prefix .. TruncateGpsLabel(target.label, 11))
    end

    local use3d = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrun3dNav ~= false)
    if not use3d or isMapShowing or (IsUnitDead and IsUnitDead("player")) or not WorldPositionToGuiRender3DPosition then
        self:HideSpeedrun3DNav()
        return
    end

    self:CreateSpeedrun3DNav()
    local nav = self._speedrun3dNav
    if not nav then return end

    local _, pwx, pwy, pwz = 0, 0, 0, 0
    if GetUnitRawWorldPosition then
        _, pwx, pwy, pwz = GetUnitRawWorldPosition("player")
    elseif GetUnitWorldPosition then
        _, pwx, pwy, pwz = GetUnitWorldPosition("player")
    end
    local pX, pY, pZ = WorldPositionToGuiRender3DPosition(pwx or 0, pwy or 0, pwz or 0)
    if pX and pY and pZ then
        nav:SetHidden(false)
        if nav.arrow then
            nav.arrow:Set3DRenderSpaceOrigin(
                pX - math.sin(worldAngle) * 2.4,
                pY + 0.35,
                pZ - math.cos(worldAngle) * 2.4
            )
            nav.arrow:Set3DRenderSpaceOrientation(-math.pi * 0.42, worldAngle, 0)
            nav.arrow:SetColor(r, g, b, 0.90)
            nav.arrow:SetHidden(false)
        end
        if nav.beacon then
            if target.mode == "3d" and (((pwx - target.wx)^2 + (pwz - target.wz)^2)^0.5 / 100) > 3 then
                local tX, tY, tZ = WorldPositionToGuiRender3DPosition(target.wx, target.wy or pwy, target.wz)
                if tX and tY and tZ then
                    nav.beacon:Set3DRenderSpaceOrigin(tX, tY + 2.8, tZ)
                    nav.beacon:Set3DRenderSpaceOrientation(0, playerHeading, 0)
                    if target.isVacant then
                        nav.beacon:SetColor(0.25, 1.0, 0.55, 0.95)
                    else
                        nav.beacon:SetColor(1.0, 0.85, 0.25, 0.90)
                    end
                    nav.beacon:SetHidden(false)
                else
                    nav.beacon:SetHidden(true)
                end
            else
                nav.beacon:SetHidden(true)
            end
        end
    else
        self:HideSpeedrun3DNav()
    end
end

function FR:StartSpeedrunGPSLoop()
    self._speedrunGpsLastState = nil
    self._wayfinderGpsLastState = nil
    self._speedrunZoneMatchCache = nil
    EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SpeedrunGPS")
    EVENT_MANAGER:RegisterForUpdate("FissalRelay_SpeedrunGPS", 50, function()
        self:UpdateSpeedrunGPS()
    end)
    self:UpdateSpeedrunGPS()
end

function FR:StopSpeedrunGPSLoop()
    self._speedrunGpsLastState = nil
    self._wayfinderGpsLastState = nil
    self._speedrunZoneMatchCache = nil
    EVENT_MANAGER:UnregisterForUpdate("FissalRelay_SpeedrunGPS")
    self:HideSpeedrun3DNav()
end

--[[ =========================================================================
     FLOATING FLIP SPEEDRUN HUD (Draggable In-Game Sprint Companion)
========================================================================= ]]--

local function StyleHudToggleButton(self, btn, isOn, onColorRgb)
    if not btn or not self.UpdateTactileTheme then return end
    if isOn then
        self:UpdateTactileTheme(btn, {
            normalBg = { onColorRgb[1] * 0.16, onColorRgb[2] * 0.16, onColorRgb[3] * 0.16, 0.95 },
            hoverBg = { onColorRgb[1] * 0.26, onColorRgb[2] * 0.26, onColorRgb[3] * 0.26, 1.0 },
            normalEdge = { onColorRgb[1], onColorRgb[2], onColorRgb[3], 0.95 },
            hoverEdge = { math.min(1, onColorRgb[1] + 0.15), math.min(1, onColorRgb[2] + 0.15), math.min(1, onColorRgb[3] + 0.15), 1.0 },
            normalTextColor = { math.min(1, onColorRgb[1] + 0.25), math.min(1, onColorRgb[2] + 0.25), math.min(1, onColorRgb[3] + 0.25), 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    else
        self:UpdateTactileTheme(btn, {
            normalBg = { 0.06, 0.06, 0.09, 0.88 },
            hoverBg = { 0.11, 0.12, 0.16, 0.95 },
            normalEdge = { 0.28, 0.28, 0.34, 0.65 },
            hoverEdge = { 0.55, 0.55, 0.65, 0.90 },
            normalTextColor = { 0.65, 0.68, 0.72, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
        })
    end
end

function FR:CreateSpeedrunHUD()
    if self.speedrunHud then return end
    if not self.savedVars or not self.savedVars.settings then return end

    local wm = WINDOW_MANAGER
    local hud = wm:CreateTopLevelWindow("FissalRelay_SpeedrunHUD")
    hud:SetDimensions(436, 232)
    hud:SetClampedToScreen(true)
    hud:SetMouseEnabled(true)
    hud:SetMovable(true)
    if hud.SetDrawTier and DT_HIGH then hud:SetDrawTier(DT_HIGH) end
    if hud.SetDrawLayer and DL_OVERLAY then hud:SetDrawLayer(DL_OVERLAY) end
    hud:SetHidden(true)

    local pos = self.savedVars.settings.speedrunHudPos
    hud:ClearAnchors()
    if pos and pos.x and pos.y and (pos.x ~= 0 or pos.y ~= 0) then
        hud:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, pos.x, pos.y)
    else
        hud:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, 48, 120)
    end
    hud:SetHandler("OnMoveStop", function(ctrl)
        self.savedVars.settings.speedrunHudPos = { x = ctrl:GetLeft(), y = ctrl:GetTop() }
    end)

    local bg = wm:CreateControl("$(parent)_Bg", hud, CT_BACKDROP)
    bg:SetAnchorFill()
    bg:SetCenterColor(0.04, 0.04, 0.06, 0.92)
    bg:SetEdgeColor(0.85, 0.62, 0.16, 0.95)
    bg:SetEdgeTexture("", 8, 1, 0)
    hud.bg = bg

    local munge = wm:CreateControl("$(parent)_Munge", hud, CT_TEXTURE)
    munge:SetAnchorFill()
    munge:SetTexture("EsoUI/Art/Performance/StatusMeterMunge.dds")
    munge:SetAlpha(0.50)

    local hdr = wm:CreateControl("$(parent)_Title", hud, CT_LABEL)
    hdr:SetAnchor(TOPLEFT, hud, TOPLEFT, 12, 7)
    hdr:SetFont("ZoFontGameBold")
    hdr:SetText("|cFF9900FLIP SPEEDRUN|r |c00FFCCRALLY|r")
    hud.titleLbl = hdr

    local closeBtn = wm:CreateControl("$(parent)_Close", hud, CT_BUTTON)
    closeBtn:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -8, 6)
    closeBtn:SetDimensions(20, 20)
    closeBtn:SetFont("ZoFontGameBold")
    closeBtn:SetNormalFontColor(0.7, 0.7, 0.7, 1)
    closeBtn:SetMouseOverFontColor(1, 0.35, 0.35, 1)
    closeBtn:SetText("×")
    closeBtn:SetHandler("OnClicked", function()
        self:ToggleSpeedrunHUD(false)
    end)

    local consoleBtn = wm:CreateControl("$(parent)_Console", hud, CT_BUTTON)
    consoleBtn:SetAnchor(RIGHT, closeBtn, LEFT, -6, 0)
    consoleBtn:SetDimensions(74, 20)
    consoleBtn:SetFont("ZoFontGameSmall")
    consoleBtn:SetNormalFontColor(0, 1, 0.85, 1)
    consoleBtn:SetMouseOverFontColor(1, 0.9, 0.4, 1)
    consoleBtn:SetText("[Checklist]")
    consoleBtn:SetHandler("OnClicked", function()
        if self.ToggleConsole then
            self:ToggleConsole(true)
            self.bidsSubView = "speedrun"
            self:SelectConsoleTab(4)
        end
    end)

    local statusLbl = wm:CreateControl("$(parent)_Status", hud, CT_LABEL)
    statusLbl:SetAnchor(TOPLEFT, hud, TOPLEFT, 12, 27)
    statusLbl:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -12, 27)
    statusLbl:SetFont("ZoFontGameSmall")
    statusLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.statusLbl = statusLbl

    local coopLbl = wm:CreateControl("$(parent)_CoopStatus", hud, CT_LABEL)
    coopLbl:SetAnchor(TOPLEFT, hud, TOPLEFT, 12, 43)
    coopLbl:SetAnchor(TOPRIGHT, hud, TOPRIGHT, -12, 43)
    coopLbl:SetFont("ZoFontGameSmall")
    coopLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.coopLbl = coopLbl

    local stopBox = wm:CreateControl("$(parent)_StopBox", hud, CT_BACKDROP)
    stopBox:SetAnchor(TOPLEFT, hud, TOPLEFT, 10, 62)
    stopBox:SetAnchor(BOTTOMRIGHT, hud, BOTTOMRIGHT, -10, -70)
    stopBox:SetCenterColor(0.06, 0.07, 0.10, 0.92)
    stopBox:SetEdgeColor(0.35, 0.28, 0.16, 0.75)
    stopBox:SetEdgeTexture("", 1, 1, 0)
    hud.stopBox = stopBox

    local gpsBox = wm:CreateControl("$(parent)_GpsBox", stopBox, CT_BACKDROP)
    gpsBox:SetAnchor(TOPRIGHT, stopBox, TOPRIGHT, -6, 6)
    gpsBox:SetAnchor(BOTTOMRIGHT, stopBox, BOTTOMRIGHT, -6, -6)
    gpsBox:SetWidth(76)
    gpsBox:SetCenterColor(0.03, 0.04, 0.06, 0.85)
    gpsBox:SetEdgeColor(0.22, 0.28, 0.34, 0.70)
    gpsBox:SetEdgeTexture("", 1, 1, 0)
    hud.gpsBox = gpsBox

    local gpsArrow = wm:CreateControl("$(parent)_GpsArrow", gpsBox, CT_TEXTURE)
    gpsArrow:SetAnchor(TOP, gpsBox, TOP, 0, 6)
    gpsArrow:SetDimensions(34, 34)
    gpsArrow:SetTexture("EsoUI/Art/MapPins/UI-WorldMapPlayerPip.dds")
    gpsArrow:SetColor(0.35, 0.38, 0.44, 0.5)
    hud.gpsArrow = gpsArrow

    local gpsDistLbl = wm:CreateControl("$(parent)_GpsDist", gpsBox, CT_LABEL)
    gpsDistLbl:SetAnchor(TOPLEFT, gpsBox, TOPLEFT, 2, 44)
    gpsDistLbl:SetAnchor(TOPRIGHT, gpsBox, TOPRIGHT, -2, 44)
    gpsDistLbl:SetHorizontalAlignment(TEXT_ALIGN_CENTER)
    gpsDistLbl:SetFont("ZoFontGameSmall")
    gpsDistLbl:SetText("--")
    hud.gpsDistLbl = gpsDistLbl

    local gpsTargetLbl = wm:CreateControl("$(parent)_GpsTarget", gpsBox, CT_LABEL)
    gpsTargetLbl:SetAnchor(TOPLEFT, gpsDistLbl, BOTTOMLEFT, 0, 1)
    gpsTargetLbl:SetAnchor(TOPRIGHT, gpsDistLbl, BOTTOMRIGHT, 0, 1)
    gpsTargetLbl:SetHorizontalAlignment(TEXT_ALIGN_CENTER)
    gpsTargetLbl:SetFont("ZoFontGameSmall")
    gpsTargetLbl:SetColor(0.75, 0.85, 0.90, 1)
    gpsTargetLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    gpsTargetLbl:SetText("GPS")
    hud.gpsTargetLbl = gpsTargetLbl

    local hubTitle = wm:CreateControl("$(parent)_HubTitle", stopBox, CT_LABEL)
    hubTitle:SetAnchor(TOPLEFT, stopBox, TOPLEFT, 8, 6)
    hubTitle:SetAnchor(TOPRIGHT, gpsBox, TOPLEFT, -8, 0)
    hubTitle:SetHeight(20)
    hubTitle:SetMaxLineCount(1)
    hubTitle:SetFont("ZoFontGameBold")
    hubTitle:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.hubTitle = hubTitle

    local stallsLbl = wm:CreateControl("$(parent)_Stalls", stopBox, CT_LABEL)
    stallsLbl:SetAnchor(TOPLEFT, hubTitle, BOTTOMLEFT, 0, 3)
    stallsLbl:SetAnchor(TOPRIGHT, hubTitle, BOTTOMRIGHT, 0, 3)
    stallsLbl:SetFont("ZoFontGameSmall")
    stallsLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.stallsLbl = stallsLbl

    local routeLbl = wm:CreateControl("$(parent)_Route", stopBox, CT_LABEL)
    routeLbl:SetAnchor(TOPLEFT, stallsLbl, BOTTOMLEFT, 0, 3)
    routeLbl:SetAnchor(TOPRIGHT, stallsLbl, BOTTOMRIGHT, 0, 3)
    routeLbl:SetFont("ZoFontGameSmall")
    routeLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.routeLbl = routeLbl

    local hintLbl = wm:CreateControl("$(parent)_Hint", stopBox, CT_LABEL)
    hintLbl:SetAnchor(TOPLEFT, routeLbl, BOTTOMLEFT, 0, 3)
    hintLbl:SetAnchor(BOTTOMRIGHT, gpsBox, BOTTOMLEFT, -8, -4)
    hintLbl:SetFont("ZoFontGameSmall")
    hintLbl:SetColor(0.80, 0.85, 0.90, 1)
    hintLbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)
    hud.hintLbl = hintLbl

    -- Action Row 1 (Port, Check/Skip, Sweep)
    local portBtn = wm:CreateControl("$(parent)_PortBtn", hud, CT_BUTTON)
    portBtn:SetAnchor(BOTTOMLEFT, hud, BOTTOMLEFT, 10, -38)
    portBtn:SetDimensions(174, 26)
    portBtn:SetFont("ZoFontGameBold")
    portBtn:SetText("Port Next Stop")
    if self.StyleTactileButton then
        self:StyleTactileButton(portBtn, {
            normalBg = { 0.04, 0.16, 0.12, 0.95 },
            hoverBg = { 0.06, 0.24, 0.18, 1.0 },
            normalEdge = { 0.15, 0.85, 0.55, 0.90 },
            hoverEdge = { 0.30, 1.00, 0.70, 1.0 },
            normalTextColor = { 0.35, 1.0, 0.65, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Speedrun Teleport",
            tooltipText = function()
                local hub, isTarget = self:GetDisplaySpeedrunHub()
                if not hub then return "No candidate stops remaining in current filter." end
                if isTarget and self._speedrunArrivedHubKey == hub.hubKey then
                    local nextAfter = self:GetNextSpeedrunHubAfter(hub.hubKey)
                    if nextAfter then
                        return string.format("Left-click: Mark %s done & port to %s\nRight-click: Choose alternate route / re-port", hub.city or "stop", nextAfter.city or "next")
                    end
                    return string.format("Left-click: Mark %s done (final stop)\nRight-click: Re-port / choose alternate route", hub.city or "stop")
                end
                local tp = hub.teleport or {}
                local costStr = (tp.cost and tp.cost > 0) and (ZO_LocalizeDecimalNumber(tp.cost) .. "g") or "Free (0g)"
                return string.format("Left-click: Port to %s via %s [%s]\nRight-click: Choose alternate route", hub.city or "?", tp.label or "None", costStr)
            end,
        })
    end
    portBtn:SetHandler("OnClicked", function()
        self:PortNextSpeedrunStop()
    end)
    portBtn:SetHandler("OnMouseUp", function(ctrl, button, upInside)
        if button == 2 and upInside and ClearMenu and AddMenuItem and ShowMenu then
            local hub = self:GetDisplaySpeedrunHub()
            if not hub then return end
            ClearMenu()
            local methods = hub.altMethods or {}
            for mIdx = 1, #methods do
                local m = methods[mIdx]
                local costTxt = (m.cost and m.cost > 0) and (" (" .. ZO_LocalizeDecimalNumber(m.cost) .. "g)") or " (Free)"
                AddMenuItem("Port " .. (hub.city or "Hub") .. ": " .. (m.label or m.shortLabel or m.name or "Route") .. costTxt, function()
                    self:ExecuteHubTeleport(hub, m)
                end)
                if hub.hubKey and m.kind ~= "locked" and not m.isPinned and self.PinPreferredHubPort then
                    AddMenuItem("|cFFD700★ Pin as Preferred Port for " .. (hub.city or "City") .. ":|r " .. (m.shortLabel or m.name or m.displayName or "Route"), function()
                        self:PinPreferredHubPort(hub.hubKey, m, hub.city)
                    end)
                end
            end
            if #methods == 0 then
                AddMenuItem("|c888888No unlocked teleport available|r", function() end)
            end
            if hub.hubKey and self.savedVars and self.savedVars.preferredHubPorts and self.savedVars.preferredHubPorts[hub.hubKey] and self.ClearPreferredHubPort then
                AddMenuItem("|cAAAAAA× Clear Pinned Port for " .. (hub.city or "City") .. "|r", function()
                    self:ClearPreferredHubPort(hub.hubKey, hub.city)
                end)
            end
            AddMenuItem("Mark " .. (hub.city or "Stop") .. " Checked / Done", function()
                self:ToggleHubChecked(hub.hubKey, true)
            end)
            ShowMenu(ctrl)
        end
    end)
    hud.portBtn = portBtn

    local checkBtn = wm:CreateControl("$(parent)_CheckBtn", hud, CT_BUTTON)
    checkBtn:SetAnchor(LEFT, portBtn, RIGHT, 6, 0)
    checkBtn:SetDimensions(118, 26)
    checkBtn:SetFont("ZoFontGameSmall")
    checkBtn:SetText("Checked / Skip")
    if self.StyleTactileButton then
        self:StyleTactileButton(checkBtn, {
            normalBg = { 0.14, 0.10, 0.04, 0.92 },
            hoverBg = { 0.22, 0.16, 0.06, 0.98 },
            normalEdge = { 0.85, 0.65, 0.15, 0.85 },
            hoverEdge = { 1.0, 0.85, 0.25, 1.0 },
            normalTextColor = { 1.0, 0.88, 0.40, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Check Off / Skip Stop",
            tooltipText = "Mark the currently displayed hub as checked off for this trade week and advance to the next stop.",
        })
    end
    checkBtn:SetHandler("OnClicked", function()
        local cur = self:GetDisplaySpeedrunHub()
        if cur then
            self:ToggleHubChecked(cur.hubKey, true)
        end
    end)
    hud.checkBtn = checkBtn

    local sweepBtn = wm:CreateControl("$(parent)_SweepBtn", hud, CT_BUTTON)
    sweepBtn:SetAnchor(BOTTOMRIGHT, hud, BOTTOMRIGHT, -10, -38)
    sweepBtn:SetDimensions(112, 26)
    sweepBtn:SetFont("ZoFontGameSmall")
    sweepBtn:SetText("Sweep")
    if self.StyleTactileButton then
        self:StyleTactileButton(sweepBtn, {
            normalBg = { 0.08, 0.08, 0.14, 0.92 },
            hoverBg = { 0.12, 0.16, 0.24, 0.98 },
            normalEdge = { 0.30, 0.60, 0.85, 0.80 },
            hoverEdge = { 0.40, 0.85, 1.00, 1.0 },
            normalTextColor = { 0.75, 0.90, 1.0, 1 },
            hoverTextColor = { 1, 1, 1, 1 },
            tooltipTitle = "Tamriel Kiosk Sweep",
            tooltipText = "Start or stop the Guild Finder & Guild ID Probe sweep to eliminate owned stalls.",
        })
    end
    sweepBtn:SetHandler("OnClicked", function()
        if self.StartKioskSweep then self:StartKioskSweep() end
    end)
    hud.sweepBtn = sweepBtn

    -- Toggle Row 2 (Auto-Port at Wayshrines, Co-op Prober, 3D In-World Guidance)
    local autoPortBtn = wm:CreateControl("$(parent)_AutoPortBtn", hud, CT_BUTTON)
    autoPortBtn:SetAnchor(BOTTOMLEFT, hud, BOTTOMLEFT, 10, -8)
    autoPortBtn:SetDimensions(136, 24)
    autoPortBtn:SetFont("ZoFontGameSmall")
    autoPortBtn:SetText("Auto-Port: OFF")
    if self.StyleTactileButton then
        self:StyleTactileButton(autoPortBtn, {
            tooltipTitle = "Auto-Port on Wayshrine Open",
            tooltipText = "When ON, walking up to any Wayshrine automatically recalls to your next Speedrun stop (pauses if a Vacant stall is flagged).",
        })
    end
    autoPortBtn:SetHandler("OnClicked", function()
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local nxt = not (self.savedVars.settings.speedrunAutoPortOnShrine == true)
        self.savedVars.settings.speedrunAutoPortOnShrine = nxt
        self:PrintChat("Speedrun Auto-Port on Wayshrine: " .. (nxt and "|c59E08AON|r" or "|c888888OFF|r"))
        self:UpdateSpeedrunHUD(true)
    end)
    hud.autoPortBtn = autoPortBtn

    local coopBtn = wm:CreateControl("$(parent)_CoopBtn", hud, CT_BUTTON)
    coopBtn:SetAnchor(LEFT, autoPortBtn, RIGHT, 4, 0)
    coopBtn:SetDimensions(136, 24)
    coopBtn:SetFont("ZoFontGameSmall")
    coopBtn:SetText("Co-op: ON")
    if self.StyleTactileButton then
        self:StyleTactileButton(coopBtn, {
            tooltipTitle = "Co-op Look-Ahead Prober",
            tooltipText = "Continuously probes Outlaws Refuges & #6+ downstream stops in the background to shrink your checklist while you run!",
        })
    end
    coopBtn:SetHandler("OnClicked", function()
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local cur = (self.savedVars.settings.speedrunCoopProbe ~= false)
        local nxt = not cur
        self.savedVars.settings.speedrunCoopProbe = nxt
        if nxt then
            self:EnsureCoopSpeedrunProbe()
        elseif self.kioskSweepState and self.kioskSweepState.active and self.kioskSweepState.isSilent and self.StopKioskSweep then
            self:StopKioskSweep("paused by Co-op toggle")
        end
        self:UpdateSpeedrunHUD(true)
    end)
    hud.coopBtn = coopBtn

    local nav3dBtn = wm:CreateControl("$(parent)_Nav3dBtn", hud, CT_BUTTON)
    nav3dBtn:SetAnchor(BOTTOMRIGHT, hud, BOTTOMRIGHT, -10, -8)
    nav3dBtn:SetDimensions(136, 24)
    nav3dBtn:SetFont("ZoFontGameSmall")
    nav3dBtn:SetText("3D Nav: ON")
    if self.StyleTactileButton then
        self:StyleTactileButton(nav3dBtn, {
            tooltipTitle = "In-World 3D Navigation Arrow",
            tooltipText = "Projects a floating 3D direction arrow in front of your character and marks learned stall locations.",
        })
    end
    nav3dBtn:SetHandler("OnClicked", function()
        if not self.savedVars.settings then self.savedVars.settings = {} end
        local cur = (self.savedVars.settings.speedrun3dNav ~= false)
        self.savedVars.settings.speedrun3dNav = not cur
        if not self.savedVars.settings.speedrun3dNav then
            self:HideSpeedrun3DNav()
        else
            self:UpdateSpeedrunGPS()
        end
        self:UpdateSpeedrunHUD(true)
    end)
    hud.nav3dBtn = nav3dBtn

    self.speedrunHud = hud
    if ZO_SimpleSceneFragment then
        self.speedrunHudFragment = ZO_SimpleSceneFragment:New(hud)
    elseif ZO_HUDFadeSceneFragment then
        self.speedrunHudFragment = ZO_HUDFadeSceneFragment:New(hud)
    end
    hud:SetHandler("OnEffectivelyShown", function()
        self:UpdateSpeedrunHUD()
        self:StartSpeedrunGPSLoop()
    end)
    hud:SetHandler("OnEffectivelyHidden", function()
        self:StopSpeedrunGPSLoop()
    end)
end

function FR:UpdateSpeedrunHudSweepButton()
    local hud = self.speedrunHud
    if not hud or not hud.sweepBtn then return end
    local st = self.kioskSweepState
    local isCoopOn = (not self.savedVars or not self.savedVars.settings or self.savedVars.settings.speedrunCoopProbe ~= false)

    if st and st.active then
        if st.pausedForZoning then
            hud.sweepBtn:SetText("Zoning...")
        elseif st.phase == "guild_finder" then
            hud.sweepBtn:SetText(string.format("Sweep %d/%d", st.passIndex or 0, st.totalPasses or 0))
        elseif st.phase == "guild_probe" then
            hud.sweepBtn:SetText(string.format("Probe %d/%d", st.probeIndex or 0, st.totalProbes or 0))
        else
            hud.sweepBtn:SetText("Sweeping...")
        end
    else
        hud.sweepBtn:SetText("Sweep")
    end

    if hud.coopLbl then
        if not isCoopOn then
            hud.coopLbl:SetText("|c777777Co-op Recon: OFF (click Co-op toggle below to resume background probing)|r")
        elseif st and st.active and st.pausedForZoning then
            hud.coopLbl:SetText(string.format("|cFFAA00Co-op #6+:|r Paused for loading screen • Cleared: |c59E08A%d|r stops", self._coopStopsCleared or 0))
        elseif st and st.active and st.phase == "guild_probe" then
            hud.coopLbl:SetText(string.format("|c00FFCCCo-op #6+:|r Probing %d/%d (%s) • Cleared: |c59E08A%d|r",
                st.probeIndex or 0, st.totalProbes or 0, TruncateGpsLabel(st.currentGuildName or "...", 18), self._coopStopsCleared or 0))
        elseif st and st.active and st.phase == "guild_finder" then
            hud.coopLbl:SetText(string.format("|c00FFCCSweep 1/2:|r %s (%d mapped) • Co-op queued next",
                st.currentPassLabel or "Guild Finder", st.kiosksHarvested or 0))
        elseif self._trickleProbePending then
            hud.coopLbl:SetText(string.format("|c59E08ACo-op #6+:|r Next look-ahead batch in 12s • Cleared: |c59E08A%d|r stops", self._coopStopsCleared or 0))
        else
            hud.coopLbl:SetText(string.format("|c88AACC%s:|r Ready • Cleared: |c59E08A%d|r stops", "Co-op #6+", self._coopStopsCleared or 0))
        end
    end
end

function FR:UpdateSpeedrunHUD(skipCollect)
    if not self.speedrunHud or self.speedrunHud:IsHidden() then return end
    local hud = self.speedrunHud
    if not skipCollect then
        self:CollectSpeedrunData()
    end
    self:UpdateSpeedrunHudSweepButton()

    local settings = (self.savedVars and self.savedVars.settings) or {}
    if hud.autoPortBtn then
        local on = (settings.speedrunAutoPortOnShrine == true)
        hud.autoPortBtn:SetText(on and "Auto-Port: ON" or "Auto-Port: OFF")
        StyleHudToggleButton(self, hud.autoPortBtn, on, { 0.25, 0.92, 0.55 })
    end
    if hud.coopBtn then
        local on = (settings.speedrunCoopProbe ~= false)
        hud.coopBtn:SetText(on and "Co-op: ON" or "Co-op: OFF")
        StyleHudToggleButton(self, hud.coopBtn, on, { 0.0, 0.88, 0.90 })
    end
    if hud.nav3dBtn then
        local on = (settings.speedrun3dNav ~= false)
        hud.nav3dBtn:SetText(on and "3D Nav: ON" or "3D Nav: OFF")
        StyleHudToggleButton(self, hud.nav3dBtn, on, { 0.95, 0.72, 0.20 })
    end

    local stats = self.speedrunStats or {}
    local isReconMode = self:IsSpeedrunReconMode()
    local totalDir = self.KIOSK_DIRECTORY_COUNT or 288

    if isReconMode then
        local openNow = stats.vacantTotal or 0
        local claimedLater = stats.claimedVacancyTotal or 0
        local totalEmpty = stats.postFlipTotalLogged or (openNow + claimedLater)
        local emptySummary = (claimedLater > 0)
            and string.format("|c59E08A%d|r (|cFF9900%d claimed|r)", totalEmpty, claimedLater)
            or string.format("|c59E08A%d|r", totalEmpty)
        hud.statusLbl:SetText(string.format("|c00FFCCDATA RECON|r  |  Verified: |c00FFCC%d/%d|r  |  Empty Logged: %s",
            stats.verifiedWeekCount or 0, totalDir, emptySummary))
    else
        local missingGuilds = self:GetMissingKioskGuilds()
        local missTxt = (#missingGuilds > 0)
            and string.format("|cFF7755Missing (%d):|r %s", #missingGuilds, missingGuilds[1].guildName)
            or "|cFFD700HIRE MODE|r"
        hud.statusLbl:SetText(string.format("%s  |  Scan: |c00FFCC%d/%d|r  |  Open: |c59E08A%d|r",
            missTxt, stats.verifiedWeekCount or 0, totalDir, stats.vacantTotal or 0))
    end

    local hub, isTarget = self:GetDisplaySpeedrunHub()
    if not hub then
        local hiddenEntrenched = tonumber(stats.entrenchedHiddenStalls) or 0
        local hiddenHubs = tonumber(stats.entrenchedHiddenHubs) or 0
        if self.speedrunFilter == "LIKELY" and hiddenEntrenched > 0 then
            hud.stopBox:SetEdgeColor(0.25, 0.95, 0.55, 0.95)
            hud.hubTitle:SetText("|c59E08A★ High-Yield Recon Complete!|r")
            hud.stallsLbl:SetText(string.format("Remaining %d stall(s) in %d hub(s) are entrenched multi-week holders.", hiddenEntrenched, hiddenHubs))
            hud.routeLbl:SetText("Click |cFFD700[Full Sweep]|r below to include low-churn entrenched stalls.")
            hud.hintLbl:SetText(string.format("Post-flip empty logged: %d (%d claimed) • /fr vacant for report",
                stats.postFlipTotalLogged or 0, stats.claimedVacancyTotal or 0))
            hud.portBtn:SetText("Full Sweep (All)")
            hud.portBtn:SetEnabled(true)
        else
            hud.stopBox:SetEdgeColor(0.35, 0.28, 0.16, 0.75)
            if isReconMode then
                hud.hubTitle:SetText("|c59E08ARecon Pass Complete!|r")
                hud.stallsLbl:SetText(string.format("All filtered stops scouted! Post-flip empty logged: %d (%d claimed).",
                    stats.postFlipTotalLogged or 0, stats.claimedVacancyTotal or 0))
                hud.routeLbl:SetText("Type |c00FFCC/fr vacant|r or open Recon Vault -> Post-Flip Empty to inspect.")
            else
                hud.hubTitle:SetText("|c59E08AChecklist Complete!|r")
                hud.stallsLbl:SetText("All filtered stops checked off or verified owned.")
                hud.routeLbl:SetText("Click Checklist -> Reset Checks to run another pass.")
            end
            hud.hintLbl:SetText("")
            hud.portBtn:SetText("No Stops Left")
            hud.portBtn:SetEnabled(false)
        end
        if hud.checkBtn then hud.checkBtn:SetText(isReconMode and "Mark Scouted" or "Checked / Skip") end
        self:UpdateSpeedrunGPS()
        return
    end

    local hasArrived = (isTarget and self._speedrunArrivedHubKey == hub.hubKey)
    local showHireAlert = ((not isReconMode) or self.speedrunFilter == "VACANT") and (hub.vacantStalls or 0) > 0

    if showHireAlert then
        hud.stopBox:SetEdgeColor(0.25, 0.95, 0.45, 1.0)
        if isReconMode then
            hud.hubTitle:SetText(string.format("|c59E08A★ LOGGED EMPTY #%d: %s|r |cAAAAAA(%s)|r",
                hub.rank or 1, hub.city or "?", hub.zone or "?"))
        elseif hasArrived then
            hud.hubTitle:SetText(string.format("|c59E08A* VACANT FOUND: %s|r |cAAAAAA(%s)|r",
                hub.city or "?", hub.zone or "?"))
        else
            hud.hubTitle:SetText(string.format("|c59E08A* HIRE NOW #%d: %s|r |cAAAAAA(%s)|r",
                hub.rank or 1, hub.city or "?", hub.zone or "?"))
        end
    else
        hud.stopBox:SetEdgeColor(hasArrived and 0.0 or 0.45, hasArrived and 0.85 or 0.35, hasArrived and 0.75 or 0.18, 0.90)
        if hasArrived then
            hud.hubTitle:SetText(string.format("|c00FFCC[AT STOP]|r |cFFD700%s|r |cAAAAAA(%s)|r  %s",
                hub.city or "?", hub.zone or "?", hub.topReasonTag or ""))
        else
            hud.hubTitle:SetText(string.format("|cFFD700#%d %s|r |cAAAAAA(%s)|r  %s",
                hub.rank or 1, hub.city or "?", hub.zone or "?", hub.topReasonTag or ""))
        end
    end

    if isReconMode and self.speedrunFilter ~= "VACANT" then
        local loggedNote = ((hub.vacantStalls or 0) > 0) and string.format(", +%d empty", hub.vacantStalls) or ""
        hud.stallsLbl:SetText(string.format("Unscouted (%d/%d%s): |cFFFFFF%s|r",
            #(hub.candidates or {}), hub.totalStalls or 0, loggedNote, hub.candidatePreview or ""))
    else
        hud.stallsLbl:SetText(string.format("Candidates (%d/%d): |cFFFFFF%s|r",
            #(hub.candidates or {}), hub.totalStalls or 0, hub.candidatePreview or ""))
    end

    local tp = hub.teleport or {}
    local costTag = (tp.cost and tp.cost > 0) and string.format(" |cAAAAAA(%sg)|r", ZO_LocalizeDecimalNumber(tp.cost)) or ""
    hud.routeLbl:SetText(string.format("Port: %s%s", tp.label or "None", costTag))
    hud.hintLbl:SetText(tp.hint or hub.topReasonDetail or "")

    if hasArrived then
        local nextAfter = self:GetNextSpeedrunHubAfter(hub.hubKey)
        hud.portBtn:SetEnabled(true)
        hud.portBtn:SetText(nextAfter and string.format("Next -> %s", nextAfter.city or "Stop") or "Finish Stop")
        if hud.checkBtn then hud.checkBtn:SetText(isReconMode and "Mark Scouted" or "Mark Done") end
    else
        hud.portBtn:SetEnabled(tp.kind ~= "locked")
        hud.portBtn:SetText(tp.kind == "locked" and "Port Locked" or string.format("Port -> %s", hub.city or "Stop"))
        if hud.checkBtn then hud.checkBtn:SetText(isReconMode and "Mark Scouted" or "Checked / Skip") end
    end
    self:UpdateSpeedrunGPS()
end

local function AttachSpeedrunHudScenes(fragment)
    -- Keep Speedrun/Wayfinder HUD attached ONLY to HUD_SCENE & HUD_UI_SCENE (detached from WORLD_MAP_SCENE)
    -- so worldMap -> hud fast-travel scene transitions never strand the fragment hidden!
    SafeAddSpeedrunFragment(HUD_SCENE, fragment)
    SafeAddSpeedrunFragment(HUD_UI_SCENE, fragment)
    SafeRemoveSpeedrunFragment(WORLD_MAP_SCENE, fragment)
    SafeRemoveSpeedrunFragment(GAMEPAD_WORLD_MAP_SCENE, fragment)
end

local function DetachSpeedrunHudScenes(fragment)
    SafeRemoveSpeedrunFragment(HUD_SCENE, fragment)
    SafeRemoveSpeedrunFragment(HUD_UI_SCENE, fragment)
    SafeRemoveSpeedrunFragment(WORLD_MAP_SCENE, fragment)
    SafeRemoveSpeedrunFragment(GAMEPAD_WORLD_MAP_SCENE, fragment)
end

local function IsInSpeedrunHudVisibleScene()
    if not SCENE_MANAGER or not SCENE_MANAGER.IsShowing then return true end
    return SCENE_MANAGER:IsShowing("hud")
        or SCENE_MANAGER:IsShowing("hudui")
end

function FR:RestoreSpeedrunHudVisibility()
    if not self._speedrunHudEnabled then return end
    self:CreateSpeedrunHUD()
    if not self.speedrunHud then return end
    AttachSpeedrunHudScenes(self.speedrunHudFragment)
    if IsInSpeedrunHudVisibleScene() then
        local wasHidden = self.speedrunHud:IsHidden()
        self.speedrunHud:SetHidden(false)
        if not wasHidden then
            if self.UpdateWayfinderHUD then
                self:UpdateWayfinderHUD()
            elseif self.UpdateSpeedrunHUD then
                self:UpdateSpeedrunHUD()
            end
            self:StartSpeedrunGPSLoop()
        end
    end
end

function FR:ShowSpeedrunHUD()
    self:CreateSpeedrunHUD()
    if not self.speedrunHud then return end
    self._speedrunHudEnabled = true
    AttachSpeedrunHudScenes(self.speedrunHudFragment)
    self:EnsureCoopSpeedrunProbe()
    -- Never call raw SetHidden(true) here during a worldMap -> hud fast-travel transition gap;
    -- let HUD_SCENE/HUD_UI_SCENE fragment lifecycle restore visibility cleanly when hud resumes.
    if IsInSpeedrunHudVisibleScene() then
        local wasHidden = self.speedrunHud:IsHidden()
        self.speedrunHud:SetHidden(false)
        if not wasHidden then
            if self.UpdateWayfinderHUD then
                self:UpdateWayfinderHUD()
            else
                self:UpdateSpeedrunHUD()
            end
            self:StartSpeedrunGPSLoop()
        end
    end
end

function FR:ToggleSpeedrunHUD(forceState)
    self:CreateSpeedrunHUD()
    if not self.speedrunHud then return end
    local isActive = (self._speedrunHudEnabled == true) or (not self.speedrunHud:IsHidden())
    local show = (forceState ~= nil) and (forceState == true) or (not isActive)
    self._speedrunHudEnabled = show
    if show then
        AttachSpeedrunHudScenes(self.speedrunHudFragment)
        -- Enable cursor mode when toggled via keybind while in world camera mode so buttons are clickable
        if forceState == nil and SetGameCameraUIMode and IsGameCameraUIModeActive and not IsGameCameraUIModeActive() then
            if not SCENE_MANAGER or not SCENE_MANAGER.IsShowing or SCENE_MANAGER:IsShowing("hud") then
                SetGameCameraUIMode(true)
            end
        end
        self:EnsureCoopSpeedrunProbe()
        if IsInSpeedrunHudVisibleScene() then
            local wasHidden = self.speedrunHud:IsHidden()
            self.speedrunHud:SetHidden(false)
            if not wasHidden then
                if self.UpdateWayfinderHUD then
                    self:UpdateWayfinderHUD()
                else
                    self:UpdateSpeedrunHUD()
                end
                self:StartSpeedrunGPSLoop()
            end
        end
    else
        DetachSpeedrunHudScenes(self.speedrunHudFragment)
        self:StopSpeedrunGPSLoop()
        self.speedrunHud:SetHidden(true)
    end
end

function FR:InitializeSpeedrunEngine()
    self:EnsureSpeedrunState()
    self:CreateSpeedrunHUD()

    if EVENT_START_FAST_TRAVEL_INTERACTION then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_SpeedrunShrineStart", EVENT_START_FAST_TRAVEL_INTERACTION, function(eventCode, nodeIndex)
            self:OnFastTravelInteractionStart(eventCode, nodeIndex)
        end)
    end
    if EVENT_END_FAST_TRAVEL_INTERACTION then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_SpeedrunShrineEnd", EVENT_END_FAST_TRAVEL_INTERACTION, function()
            self:OnFastTravelInteractionEnd()
        end)
    end
    if EVENT_PLAYER_DEACTIVATED then
        EVENT_MANAGER:RegisterForEvent(self.name .. "_SpeedrunZoneLeave", EVENT_PLAYER_DEACTIVATED, function()
            if self.ClearTeleportInFlightLock then
                self:ClearTeleportInFlightLock()
            end
            self._speedrunMapPinCache = nil
            self:HideSpeedrun3DNav()
        end)
    end
    if CALLBACK_MANAGER and CALLBACK_MANAGER.RegisterCallback then
        CALLBACK_MANAGER:RegisterCallback("OnWorldMapChanged", function()
            self._speedrunMapPinCache = nil
            if self._speedrunHudEnabled then
                self:UpdateSpeedrunGPS()
            end
        end)
    end
end
