#!/usr/bin/env bash
# Tworzy przykładowe projekty i własne ogniwa do zrzutów ekranu w instrukcji.
# Użycie: scripts/docs-sample-data.sh <katalog-HOME>   (dane trafiają do <HOME>/.local/share/pakieciarka)
set -euo pipefail
HOME_DIR="${1:?podaj katalog HOME dla danych przykładowych}"
D="$HOME_DIR/.local/share/pakieciarka"
mkdir -p "$D/projects"
python3 - "$D" <<'PY'
import json, os, sys, time
d = sys.argv[1]
now = int(time.time() * 1000)
day = 86400000

def cell(name, cap, amp, ir, w, vmin=2.5):
    return {"name": name, "format": "18650", "chemistry": "LiIon", "diameter_mm": 18.4, "length_mm": 65.2,
            "capacity_mah": cap, "nominal_v": 3.6, "max_v": 4.2, "min_v": vmin, "max_cont_a": amp,
            "ir_mohm": ir, "weight_g": w}

c35e = cell("Samsung INR18650-35E", 3400, 8, 35, 50)
p28a = cell("Molicel INR-18650-P28A", 2800, 35, 12, 46)
mj1 = cell("LG INR18650-MJ1", 3500, 10, 35, 46)
vtc6 = cell("Sony/Murata US18650VTC6", 3000, 15, 13, 46.6)

daly = {"name": "Daly standard (port wspólny)", "manufacturer": "Daly", "chemistries": ["LiIon", "LiFePO4"],
        "s_min": 3, "s_max": 24, "currents_a": [15.0, 20.0, 30.0, 40.0, 60.0, 80.0, 100.0],
        "balancing": "Passive", "balance_ma": 35.0, "port": "Common", "smart": False, "ntc": 1, "b0_first": True,
        "pad_labels": "Taps", "verified": False,
        "notes": "Osobne płytki dla Li-ion i LiFePO4 oraz dla każdej liczby S — zamów wariant na konkretne S i chemię. Instrukcja Daly: najpierw B−, potem B1…BS."}
daly_sep = dict(daly, name="Daly standard (port osobny)", currents_a=[15.0, 20.0, 30.0, 40.0, 60.0], port="Separate",
                notes="Prąd ładowania zwykle niższy niż rozładowania — sprawdź na etykiecie. Osobne płytki dla Li-ion i LiFePO4.")
generic = {"name": "BMS bez marki (moduł z polami lutowniczymi)", "manufacturer": "—", "chemistries": ["LiIon", "LiFePO4"],
           "s_min": 2, "s_max": 8, "currents_a": [10.0, 20.0, 30.0, 40.0], "balancing": "Passive", "balance_ma": 30.0,
           "port": "Common", "smart": False, "ntc": 0, "b0_first": True, "pad_labels": "Voltages", "verified": False,
           "notes": "Tanie moduły (np. do elektronarzędzi): pola lutownicze opisane narastającym napięciem — 0V, 3.7V, 7.4V … zamiast B0, B1, B2. Często bez balansowania albo z bardzo małym prądem — sprawdź opis. Osobne płytki dla Li-ion i LiFePO4."}

projects = {
    "ebike": (0, {"name": "E-bike 13S5P 48 V", "cell": c35e, "s": 13, "p": 5, "load_a": 25, "bms": daly}),
    "wkretarka": (1 / 24, {"name": "Wkrętarka 5S2P", "cell": p28a, "s": 5, "p": 2, "load_a": 40, "bms": daly_sep}),
    "magazyn": (2, {"name": "Magazyn energii 14S10P", "cell": mj1, "s": 14, "p": 10, "load_a": 60, "layout": {"arrangement": "Honeycomb"}, "heat_lead": "First"}),
    "narzedzie": (3, {"name": "Akumulator 18 V 5S2P", "cell": p28a, "s": 5, "p": 2, "load_a": 20, "bms": generic}),
    "hulajnoga": (5, {"name": "Hulajnoga 10S3P", "cell": vtc6, "s": 10, "p": 3, "load_a": 25, "layout": {"arrangement": "Honeycomb"}}),
    "moduly": (7, {"name": "Rower cargo 2×(7S3P)", "cell": p28a, "s": 7, "p": 3, "load_a": 40, "mod_series": 2, "mod_parallel": 2}),
}
for pid, (age_days, proj) in projects.items():
    with open(os.path.join(d, "projects", pid + ".json"), "w") as f:
        json.dump({"id": pid, "modified_ms": int(now - age_days * day), "project": proj}, f, ensure_ascii=False)

cells = [cell("Odzysk z laptopa (2000 mAh)", 2000, 4, 80, 44, vmin=3.0), cell("Samsung 35E — partia 2026-09", 3350, 8, 38, 49.5)]
with open(os.path.join(d, "cells.json"), "w") as f:
    json.dump(cells, f, ensure_ascii=False)
PY
echo "Dane przykładowe: $D"
