-- KovSuite - Quest Plates: jefes de cada mazmorra y banda (generado con los datos del juego; no editar)
-- [ID del mapa] = { { id = encuentros, npc = personajes }, ... }, en el orden del juego
local _, ns = ...

ns.Bosses = {
    [13] = { -- Test Dungeon
        { id = { 3078 }, npc = { 231661 } }, -- Rahuz
    },
    [33] = { -- Shadowfang Keep
        { id = { 2748 }, npc = { 3914 } }, -- Rethilgore
        { id = { 2749 }, npc = { 3886 } }, -- Razorclaw the Butcher
        { id = { 2750 }, npc = { 3887 } }, -- Baron Silverlaine
        { id = { 2751 }, npc = { 4278 } }, -- Commander Springvale
        { id = { 2752 }, npc = { 4279 } }, -- Odo the Blindwatcher
        { id = { 2753 }, npc = { 4274 } }, -- Fenrus the Devourer
        { id = { 2754 }, npc = { 3927 } }, -- Wolf Master Nandos
        { id = { 2755 }, npc = { 4275 } }, -- Archmage Arugal
    },
    [34] = { -- Stormwind Stockade
        { id = { 2756 }, npc = { 1696 } }, -- Targorr the Dread
        { id = { 2757 }, npc = { 1666 } }, -- Kam Deepfury
        { id = { 2758 }, npc = { 1717 } }, -- Hamhock
        { id = { 2759 }, npc = { 1663 } }, -- Dextren Ward
        { id = { 2760 }, npc = { 1716 } }, -- Bazil Thredd
    },
    [36] = { -- Deadmines
        { id = { 2741 }, npc = { 644 } }, -- Rhahk'Zor
        { id = { 2742 }, npc = { 643 } }, -- Sneed
        { id = { 3676 }, npc = { 3586 } }, -- Miner Johnson
        { id = { 2743 }, npc = { 1763 } }, -- Gilnid
        { id = { 2744 }, npc = { 647 } }, -- Captain Greenskin
        { id = { 2745 }, npc = { 646 } }, -- Mr. Smite
        { id = { 2746 }, npc = { 645 } }, -- Cookie
        { id = { 2747 }, npc = { 639 } }, -- Edwin VanCleef
    },
    [43] = { -- Wailing Caverns
        { id = { 585 }, npc = { 3671 } }, -- Lady Anacondra
        { id = { 586 }, npc = { 3669 } }, -- Lord Cobrahn
        { id = { 587 }, npc = { 3653 } }, -- Kresh
        { id = { 588 }, npc = { 3670 } }, -- Lord Pythas
        { id = { 589 }, npc = { 3674 } }, -- Skum
        { id = { 590 }, npc = { 3673 } }, -- Lord Serpentis
        { id = { 591 }, npc = { 5775 } }, -- Verdan the Everliving
        { id = { 592 }, npc = { 3654 } }, -- Mutanus the Devourer
    },
    [47] = { -- Razorfen Kraul
        { id = { 2773 }, npc = { 6168 } }, -- Roogug
        { id = { 2774 }, npc = { 4424 } }, -- Aggem Thorncurse
        { id = { 2775 }, npc = { 4428 } }, -- Death Speaker Jargba
        { id = { 2776 }, npc = { 4420 } }, -- Overlord Ramtusk
        { id = { 2777 }, npc = { 4422 } }, -- Agathelos the Raging
        { id = { 2778 }, npc = { 4421 } }, -- Charlga Razorflank
    },
    [48] = { -- Blackfathom Deeps
        { id = { 2916, 2761, 2697 }, npc = { 4887 } }, -- Ghamoo-ra
        { id = { 2915, 2762, 2699 }, npc = { 4831 } }, -- Lady Sarevess
        { id = { 2913, 2764, 2710 }, npc = { 12902 } }, -- Lorgus Jett
        { id = { 2912, 2765 }, npc = { 4830 } }, -- Old Serra'kis
        { id = { 2911, 2766, 2825 }, npc = { 4832 } }, -- Twilight Lord Kelris
        { id = { 2694 }, npc = { 12876 } }, -- Baron Aquanis
        { id = { 2910, 2767, 2891 }, npc = { 4829 } }, -- Aku'mai
        { id = { 2704 }, npc = { 6243 } }, -- Gelihast
    },
    [70] = { -- Uldaman
        { id = { 547 }, npc = { 6910 } }, -- Revelosh
        { id = { 548 }, npc = { 6906, 6907, 6908 } }, -- The Lost Dwarves
        { id = { 549 }, npc = { 7228 } }, -- Ironaya
        { id = { 1887 }, npc = { 7023 } }, -- Obsidian Sentinel
        { id = { 551 }, npc = { 7206 } }, -- Ancient Stone Keeper
        { id = { 552 }, npc = { 7291 } }, -- Galgann Firehammer
        { id = { 553 }, npc = { 4854 } }, -- Grimlok
        { id = { 554 }, npc = { 2748 } }, -- Archaedas
    },
    [90] = { -- Gnomeregan
        { id = { 2768, 2925 }, npc = { 7361 } }, -- Grubbis
        { id = { 2769, 2928 }, npc = { 7079 } }, -- Viscous Fallout
        { id = { 2770, 2927 }, npc = { 6235 } }, -- Electrocutioner 6000
        { id = { 2771, 2899 }, npc = { 6229 } }, -- Crowd Pummeler 9-60
        { id = { 2772, 2940 }, npc = { 7800 } }, -- Mekgineer Thermaplugg
    },
    [109] = { -- Sunken Temple
        { id = { 492, 3583, 2956 }, npc = { 8443 } }, -- Avatar of Hakkar
        { id = { 2952, 3582, 2814 }, npc = { 8580 } }, -- Atal'alarion
        { id = { 488, 3589 }, npc = { 5710 } }, -- Jammal'an the Prophet
        { id = { 486, 3588 }, npc = { 5721 } }, -- Dreamscythe
        { id = { 487, 3587 }, npc = { 5720 } }, -- Weaver
        { id = { 3584, 2959, 493 }, npc = { 5709 } }, -- Shade of Eranikus
        { id = { 2955 }, npc = { 5721, 5720 } }, -- Dreamscythe and Weaver
        { id = { 3585, 491 }, npc = { 5722 } }, -- Hazzas
        { id = { 3586, 490 }, npc = { 5719 } }, -- Morphaz
        { id = { 2957 }, npc = { 5710, 5711 } }, -- Jammal'an and Ogom
        { id = { 2958 }, npc = { 5719, 5722 } }, -- Morphaz and Hazzas
    },
    [129] = { -- Razorfen Downs
        { id = { 2780 }, npc = { 7355 } }, -- Tuten'kash
        { id = { 2781 }, npc = { 7356 } }, -- Plaguemaw the Rotting
        { id = { 2782 }, npc = { 7357 } }, -- Mordresh Fire Eye
        { id = { 2783 }, npc = { 7354 } }, -- Ragglesnout
        { id = { 2784 }, npc = { 8567 } }, -- Glutton
        { id = { 2785 }, npc = { 7358 } }, -- Amnennar the Coldbringer
    },
    [189] = { -- Scarlet Monastery
        { id = { 444 }, npc = { 3983 } }, -- Interrogator Vishas
        { id = { 2779 }, npc = { 4543 } }, -- Bloodmage Thalnos
        { id = { 446 }, npc = { 3974 } }, -- Houndmaster Loksey
        { id = { 447 }, npc = { 6487 } }, -- Arcanist Doan
        { id = { 448 }, npc = { 3975 } }, -- Herod
        { id = { 449 }, npc = { 4542 } }, -- High Inquisitor Fairbanks
        { id = { 450 }, npc = { 3977 } }, -- High Inquisitor Whitemane
    },
    [209] = { -- Zul'Farrak
        { id = { 593 }, npc = { 7795 } }, -- Hydromancer Velratha
        { id = { 594 }, npc = { 7273 } }, -- Gahz'rilla
        { id = { 595 }, npc = { 8127 } }, -- Antu'sul
        { id = { 596 }, npc = { 7272 } }, -- Theka the Martyr
        { id = { 597 }, npc = { 7271 } }, -- Witch Doctor Zum'rah
        { id = { 598 }, npc = { 7796 } }, -- Nekrum Gutchewer
        { id = { 599 }, npc = { 7275 } }, -- Shadowpriest Sezz'ziz
        { id = { 600 }, npc = { 7267 } }, -- Chief Ukorz Sandscalp
    },
    [229] = { -- Blackrock Spire
        { id = { 267 }, npc = { 9196 } }, -- Highlord Omokk
        { id = { 268 }, npc = { 9236 } }, -- Shadow Hunter Vosh'gajin
        { id = { 269 }, npc = { 9237 } }, -- War Master Voone
        { id = { 270 }, npc = { 10596 } }, -- Mother Smolderweb
        { id = { 271 }, npc = { 10584 } }, -- Urok Doomhowl
        { id = { 272 }, npc = { 9736 } }, -- Quartermaster Zigris
        { id = { 274 }, npc = { 10220 } }, -- Halycon
        { id = { 273 }, npc = { 10268 } }, -- Gizrul the Slavener
        { id = { 275 }, npc = { 9568 } }, -- Overlord Wyrmthalak
        { id = { 3062 }, npc = { 9816 } }, -- Pyroguard Emberseer
        { id = { 3063 }, npc = { 10429 } }, -- Warchief Rend Blackhand
        { id = { 3068 }, npc = { 10430 } }, -- The Beast
        { id = { 3069 }, npc = { 10363 } }, -- General Drakkisath
        { id = { 3070 }, npc = { 16042 } }, -- Lord Valthalak
        { id = { 3761 }, npc = { 16080 } }, -- Mor Grayhoof
    },
    [230] = { -- Blackrock Depths
        { id = { 227 }, npc = { 9018 } }, -- High Interrogator Gerstahn
        { id = { 228 }, npc = { 9025 } }, -- Lord Roccor
        { id = { 229 }, npc = { 9319 } }, -- Houndmaster Grebmar
        { id = { 3758 }, npc = { 16059 } }, -- Theldren
        { id = { 231 }, npc = { 9024 } }, -- Pyromancer Loregrain
        { id = { 232 }, npc = { 9017 } }, -- Lord Incendius
        { id = { 233 }, npc = { 9041 } }, -- Warder Stilgiss
        { id = { 234 }, npc = { 9056 } }, -- Fineous Darkvire
        { id = { 235 }, npc = { 9016 } }, -- Bael'Gar
        { id = { 236 }, npc = { 9033 } }, -- General Angerforge
        { id = { 237 }, npc = { 8983 } }, -- Golem Lord Argelmach
        { id = { 238 }, npc = { 9537 } }, -- Hurley Blackbreath
        { id = { 239 }, npc = { 9502 } }, -- Phalanx
        { id = { 240 }, npc = { 9543 } }, -- Ribbly Screwspigot
        { id = { 241 }, npc = { 9499 } }, -- Plugger Spazzring
        { id = { 242 }, npc = { 9156 } }, -- Ambassador Flamelash
        { id = { 243 }, npc = { 9039 } }, -- The Seven
        { id = { 244 }, npc = { 9938 } }, -- Magmus
        { id = { 2789 }, npc = { 8929 } }, -- Princess Moira Bronzebeard
        { id = { 2790 }, npc = { 9019 } }, -- Emperor Dagran Thaurissan
    },
    [249] = { -- Onyxia's Lair
        { id = { 1084 }, npc = { 10184 } }, -- Onyxia
    },
    [289] = { -- Scholomance
        { id = { 2805 }, npc = { 10506 } }, -- Kirtonos
        { id = { 2804 }, npc = { 10503 } }, -- Jandice Barov
        { id = { 2811 }, npc = { 11622 } }, -- Rattlegore
        { id = { 2809 }, npc = { 10433 } }, -- Marduk Blackpool
        { id = { 2813 }, npc = { 10432 } }, -- Vectus
        { id = { 3055 }, npc = { 16118 } }, -- Kormok
        { id = { 2803 }, npc = { 10505 } }, -- Instructor Malicia
        { id = { 2802 }, npc = { 11261 } }, -- Doctor Theolen Krastinov
        { id = { 2808 }, npc = { 10901 } }, -- Lorekeeper Polkelt
        { id = { 2812 }, npc = { 10507 } }, -- The Ravenian
        { id = { 2807 }, npc = { 10504 } }, -- Lord Alexei Barov
        { id = { 2806 }, npc = { 10502 } }, -- Lady Illucia Barov
        { id = { 2801 }, npc = { 1853 } }, -- Darkmaster Gandling
    },
    [309] = { -- Zul'Gurub
        { id = { 785 }, npc = { 14517 } }, -- High Priestess Jeklik
        { id = { 784 }, npc = { 14507 } }, -- High Priest Venoxis
        { id = { 786 }, npc = { 14510 } }, -- High Priestess Mar'li
        { id = { 787 }, npc = { 11382 } }, -- Bloodlord Mandokir
        { id = { 788 }, npc = { 15081, 15083, 15084, 15085 } }, -- Edge of Madness
        { id = { 789 }, npc = { 14509 } }, -- High Priest Thekal
        { id = { 790 }, npc = { 15114 } }, -- Gahz'ranka
        { id = { 791 }, npc = { 14515 } }, -- High Priestess Arlokk
        { id = { 792 }, npc = { 11380 } }, -- Jin'do the Hexxer
        { id = { 793 }, npc = { 14834 } }, -- Hakkar
    },
    [329] = { -- Stratholme
        { id = { 473 }, npc = { 10558 } }, -- Hearthsinger Forresten
        { id = { 474 }, npc = { 10808 } }, -- Timmy the Cruel
        { id = { 476 }, npc = { 11032 } }, -- Malor the Zealous
        { id = { 475 }, npc = { 10997 } }, -- Cannon Master Willey
        { id = { 477 }, npc = { 10811 } }, -- Archivist Galford
        { id = { 478 }, npc = { 10813 } }, -- Balnazzar
        { id = { 472 }, npc = { 10516 } }, -- The Unforgiven
        { id = { 479 }, npc = { 10436 } }, -- Baroness Anastari
        { id = { 480 }, npc = { 10437 } }, -- Nerub'enkan
        { id = { 481 }, npc = { 10438 } }, -- Maleki the Pallid
        { id = { 482 }, npc = { 10435 } }, -- Magistrate Barthilas
        { id = { 483 }, npc = { 10439 } }, -- Ramstein the Gorger
        { id = { 484 }, npc = { 10440 } }, -- Baron Rivendare
        { id = { 2795 }, npc = { 11121 } }, -- Black Guard Swordsmith
        { id = { 2796 }, npc = { 11120 } }, -- Crimson Hammersmith
        { id = { 2797 }, npc = { 11058 } }, -- Ezra Grimm
        { id = { 2798 }, npc = { 11143 } }, -- Postmaster Malown
        { id = { 2799 }, npc = { 10393 } }, -- Skul
        { id = { 2800 }, npc = { 10809 } }, -- Stonespine
        { id = { 3760 }, npc = { 16101, 16102 } }, -- Jarien and Sothos
    },
    [349] = { -- Maraudon
        { id = { 422 }, npc = { 13282 } }, -- Noxxion
        { id = { 423 }, npc = { 12258 } }, -- Razorlash
        { id = { 427 }, npc = { 13601 } }, -- Tinkerer Gizlock
        { id = { 424 }, npc = { 12236 } }, -- Lord Vyletongue
        { id = { 425 }, npc = { 12225 } }, -- Celebras the Cursed
        { id = { 426 }, npc = { 12203 } }, -- Landslide
        { id = { 428 }, npc = { 13596 } }, -- Rotgrip
        { id = { 429 }, npc = { 12201 } }, -- Princess Theradras
    },
    [389] = { -- Ragefire Chasm
        { id = { 2732 }, npc = { 11517 } }, -- Oggleflint
        { id = { 2733 }, npc = { 11520 } }, -- Taragaman the Hungerer
        { id = { 2734 }, npc = { 11518 } }, -- Jergosh the Invoker
        { id = { 2735 }, npc = { 11519 } }, -- Bazzalan
    },
    [409] = { -- Molten Core
        { id = { 663 }, npc = { 12118 } }, -- Lucifron
        { id = { 664 }, npc = { 11982 } }, -- Magmadar
        { id = { 665 }, npc = { 12259 } }, -- Gehennas
        { id = { 666 }, npc = { 12057 } }, -- Garr
        { id = { 667 }, npc = { 12264 } }, -- Shazzrah
        { id = { 668 }, npc = { 12056 } }, -- Baron Geddon
        { id = { 669 }, npc = { 12098 } }, -- Sulfuron Harbinger
        { id = { 670 }, npc = { 11988 } }, -- Golemagg the Incinerator
        { id = { 671 }, npc = { 12018 } }, -- Majordomo Executus
        { id = { 672 }, npc = { 11502 } }, -- Ragnaros
    },
    [429] = { -- Dire Maul
        { id = { 343 }, npc = { 11490 } }, -- Zevrim Thornhoof
        { id = { 344 }, npc = { 13280 } }, -- Hydrospawn
        { id = { 345 }, npc = { 14327 } }, -- Lethtendris
        { id = { 2792 }, npc = { 14354 } }, -- Pusillin
        { id = { 346 }, npc = { 11492 } }, -- Alzzin the Wildshaper
        { id = { 3759 }, npc = { 16097 } }, -- Isalien
        { id = { 350 }, npc = { 11489 } }, -- Tendris Warpwood
        { id = { 347 }, npc = { 11488 } }, -- Illyanna Ravenoak
        { id = { 348 }, npc = { 11487 } }, -- Magister Kalendris
        { id = { 349 }, npc = { 11496 } }, -- Immol'thar
        { id = { 361 }, npc = { 11486 } }, -- Prince Tortheldrin
        { id = { 362 }, npc = { 14326 } }, -- Guard Mol'dar
        { id = { 363 }, npc = { 14322 } }, -- Stomper Kreeg
        { id = { 364 }, npc = { 14321 } }, -- Guard Fengus
        { id = { 365 }, npc = { 14323 } }, -- Guard Slip'kik
        { id = { 366 }, npc = { 14325 } }, -- Captain Kromcrush
        { id = { 367 }, npc = { 14324 } }, -- Cho'Rush the Observer
        { id = { 368 }, npc = { 11501 } }, -- King Gordok
        { id = { 2793 }, npc = { 14506 } }, -- Lord Hel'nurath
        { id = { 2794 }, npc = { 11467 } }, -- Tsu'zee
    },
    [469] = { -- Blackwing Lair
        { id = { 610 }, npc = { 12435 } }, -- Razorgore the Untamed
        { id = { 611 }, npc = { 13020 } }, -- Vaelastrasz the Corrupt
        { id = { 612 }, npc = { 12017 } }, -- Broodlord Lashlayer
        { id = { 613 }, npc = { 11983 } }, -- Firemaw
        { id = { 614 }, npc = { 14601 } }, -- Ebonroc
        { id = { 615 }, npc = { 11981 } }, -- Flamegor
        { id = { 616 }, npc = { 14020 } }, -- Chromaggus
        { id = { 617 }, npc = { 11583 } }, -- Nefarian
    },
    [509] = { -- Ruins of Ahn'Qiraj
        { id = { 718 }, npc = { 15348 } }, -- Kurinnaxx
        { id = { 719 }, npc = { 15341 } }, -- General Rajaxx
        { id = { 720 }, npc = { 15340 } }, -- Moam
        { id = { 721 }, npc = { 15370 } }, -- Buru the Gorger
        { id = { 722 }, npc = { 15369 } }, -- Ayamiss the Hunter
        { id = { 723 }, npc = { 15339 } }, -- Ossirian the Unscarred
    },
    [531] = { -- Ahn'Qiraj Temple
        { id = { 709 }, npc = { 15263 } }, -- The Prophet Skeram
        { id = { 710 }, npc = { 15511, 15543, 15544 } }, -- Silithid Royalty
        { id = { 711 }, npc = { 15516 } }, -- Battleguard Sartura
        { id = { 712 }, npc = { 15510 } }, -- Fankriss the Unyielding
        { id = { 713 }, npc = { 15299 } }, -- Viscidus
        { id = { 714 }, npc = { 15509 } }, -- Princess Huhuran
        { id = { 715 }, npc = { 15276, 15275 } }, -- Twin Emperors
        { id = { 716 }, npc = { 15517 } }, -- Ouro
        { id = { 717 }, npc = { 15727 } }, -- C'thun
    },
    [533] = { -- Naxxramas
        { id = { 1107 }, npc = { 15956 } }, -- Anub'Rekhan
        { id = { 1110 }, npc = { 15953 } }, -- Grand Widow Faerlina
        { id = { 1116 }, npc = { 15952 } }, -- Maexxna
        { id = { 1117 }, npc = { 15954 } }, -- Noth the Plaguebringer
        { id = { 1112 }, npc = { 15936 } }, -- Heigan the Unclean
        { id = { 1115 }, npc = { 16011 } }, -- Loatheb
        { id = { 1113 }, npc = { 16061 } }, -- Instructor Razuvious
        { id = { 1109 }, npc = { 16060 } }, -- Gothik the Harvester
        { id = { 1121 }, npc = { 16062, 16064, 16065, 16063 } }, -- The Four Horsemen
        { id = { 1118 }, npc = { 16028 } }, -- Patchwerk
        { id = { 1111 }, npc = { 15931 } }, -- Grobbulus
        { id = { 1108 }, npc = { 15932 } }, -- Gluth
        { id = { 1120 }, npc = { 15928 } }, -- Thaddius
        { id = { 1119 }, npc = { 15989 } }, -- Sapphiron
        { id = { 1114 }, npc = { 15990 } }, -- Kel'Thuzad
    },
    [2720] = { -- The Searing Basin
        { id = { 3025 }, npc = { 227866 } }, -- Testwerk
    },
    [2784] = { -- Demon Fall Canyon
        { id = { 3023 }, npc = { 226923 } }, -- Grimroot
        { id = { 3029 }, npc = { 229733 } }, -- Zilbagob
        { id = { 3024 }, npc = { 6072 } }, -- Diathorus the Seeker
        { id = { 3080 }, npc = { 232632 } }, -- Azgaloth
    },
    [2789] = { -- The Tainted Scar
        { id = { 3026 }, npc = { 12397 } }, -- Lord Kazzak
    },
    [2791] = { -- Storm Cliffs
        { id = { 3027 }, npc = { 6109 } }, -- Azuregos
    },
    [2804] = { -- The Crystal Vale
        { id = { 3079 }, npc = { 14435 } }, -- Prince Thunderaan
    },
    [2832] = { -- Nightmare Grove
        { id = { 3111 }, npc = { 14889 } }, -- Emeriss
        { id = { 3112 }, npc = { 14888 } }, -- Lethon
        { id = { 3113 }, npc = { 14890 } }, -- Taerar
        { id = { 3114 }, npc = { 14887 } }, -- Ysondre
    },
    [2856] = { -- Scarlet Enclave
        { id = { 3185 }, npc = { 10813 } }, -- Balnazzar
        { id = { 3187 }, npc = { 242563 } }, -- Beatrix
        { id = { 3186 }, npc = { 238954 } }, -- Solistrasza
    },
    [2875] = { -- Karazhan Crypts
        { id = { 3141 }, npc = { 237964 } }, -- Harbinger of Sin
        { id = { 3145 }, npc = { 218931 } }, -- Dark Rider
        { id = { 3143 }, npc = { 237439 } }, -- Kharon
        { id = { 3152 }, npc = { 238678 } }, -- Unk'omon
        { id = { 3170 }, npc = { 256275 } }, -- Kaigy Maryla
        { id = { 3171 }, npc = { 256273 } }, -- Sairuh Maryla
    },
    [2921] = { -- Naxxramas
        { id = { 3296 }, npc = { 16775 } }, -- Spirit of Mograine
    },
    [2959] = { -- City of Dalaran
        { id = { 3298 }, npc = { 245999 } }, -- Arcane Anomaly
        { id = { 3299 }, npc = { 246003 } }, -- Fel Ancient
        { id = { 3300 }, npc = { 246008 } }, -- Mana Devourer
        { id = { 3301 }, npc = { 14689 } }, -- Mana Elemental
        { id = { 3302 }, npc = { 246017 } }, -- Unstable Sentinel
        { id = { 3310 }, npc = { 247032 } }, -- Lyn the Ignored
        { id = { 3311 }, npc = { 247126 } }, -- Atrexis the Grave Knight
        { id = { 3312 }, npc = { 246931 } }, -- Mana Wraith
        { id = { 3303 }, npc = { 246020 } }, -- Shade of the Archmage
    },
    [2970] = { -- The Drowned City
        { id = { 3474 }, npc = { 258905 } }, -- Zul'Alai
        { id = { 3475 }, npc = { 258924 } }, -- Var'Taka
        { id = { 3476 }, npc = { 260042 } }, -- Captain Dreadrise
        { id = { 3511 }, npc = { 263886 } }, -- Primeval Elemental
        { id = { 3479 }, npc = { 260243 } }, -- Min'loth the Serpent
    },
    [2974] = { -- Blackmaw Hold
        { id = { 3315 }, npc = { 247195 } }, -- Withermaw
        { id = { 3316 }, npc = { 247206 } }, -- Impaan the Imprisoner
        { id = { 3327 }, npc = { 247209 } }, -- Elder Shaman Bloodmane
        { id = { 3322 }, npc = { 247198 } }, -- Bonesnout the Unbroken
        { id = { 3334 }, npc = { 247234 } }, -- Varrox Bleakhoof
        { id = { 3323 }, npc = { 247207 } }, -- Blackmaw Behemoth
        { id = { 3336 }, npc = { 247231 } }, -- Unbound Spirit
    },
    [2981] = { -- Hyjal Summit
        { id = { 3337 }, npc = { 249790 } }, -- Bandalar, Summit Guardian
        { id = { 3338 }, npc = { 250070 } }, -- Old Gloomlurker
        { id = { 3343 }, npc = { 250074 } }, -- Tracker Stillwind
        { id = { 3344 }, npc = { 250076 } }, -- Ancient of Decay
        { id = { 3345 }, npc = { 250075 } }, -- Gharalis the Abyssal
        { id = { 3348 }, npc = { 250078 } }, -- Nythus the Dreambound
    },
    [2994] = { -- Alcaz Prison
        { id = { 3403 }, npc = { 255391 } }, -- Overseer Wrex
        { id = { 3410 }, npc = { 255997 } }, -- Tidemistress Ca'zass
        { id = { 3418 }, npc = { 257016 } }, -- Katerina the Cleaner
        { id = { 3415 }, npc = { 256236 } }, -- The Questioner
        { id = { 3409 }, npc = { 255702 } }, -- Blazeroar
    },
    [2998] = { -- Excavation Site: Wetlands
        { id = { 3480 }, npc = { 260322 } }, -- Saltspine
        { id = { 3481 }, npc = { 260325 } }, -- Shadetooth
        { id = { 3644 }, npc = { 260808 } }, -- Highland Horror
        { id = { 3482 }, npc = { 260326 } }, -- Relic Guardian
    },
    [2999] = { -- Ruins of Lordaeron
        { id = { 3353 }, npc = { 250483 } }, -- Witherfang
        { id = { 3357 }, npc = { 250631 } }, -- The Abandoned
        { id = { 3408 }, npc = { 255699 } }, -- Lordaeron Captain
        { id = { 3411 }, npc = { 256035 } }, -- Viktor the Vile
        { id = { 3412 }, npc = { 256097 } }, -- Bjork
        { id = { 3354 }, npc = { 250657 } }, -- Rath'mael
    },
    [3001] = { -- The Shaper's Terrace
        { id = { 3498 }, npc = { 253201 } }, -- Titanosaur
        { id = { 3500 }, npc = { 261812 } }, -- Thunderhoof
        { id = { 3501 }, npc = { 261813 } }, -- Venomridge
        { id = { 3507 }, npc = { 262127 } }, -- Direhorn Matriarch
        { id = { 3503 }, npc = { 261974 } }, -- Cinder
        { id = { 3504 }, npc = { 261993 } }, -- King Op
        { id = { 3597 }, npc = { 262297 } }, -- Snowtalon
        { id = { 3505 }, npc = { 262081 } }, -- Bolt
        { id = { 3600 }, npc = { 272561 } }, -- Vitrix
        { id = { 3502 }, npc = { 261809 } }, -- Nanaya
    },
    [3039] = { -- Krol'dok Stronghold
        { id = { 3450 }, npc = { 258966 } }, -- Slavecrusher Grox
        { id = { 3452 }, npc = { 258972 } }, -- Twilight Commander Zarmok
        { id = { 3449 }, npc = { 258964 } }, -- Nar'gurk
    },
    [3065] = { -- The Hall of Thanes
        { id = { 3493 }, npc = { 261306 } }, -- Faldrim Anvilmar
        { id = { 3494 }, npc = { 261311 } }, -- Plunder
        { id = { 3496 }, npc = { 261319 } }, -- Durgen Dirgehammer
    },
}
