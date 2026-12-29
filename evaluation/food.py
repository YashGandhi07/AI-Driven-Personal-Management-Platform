"""Scores food recognition on photos other people took and labelled: 10 of each of the 101 dishes in Food-101's validation part
(ETH Zurich, for research; not in this repository).

    python evaluation/food.py <folder with NNN-row.jpg and names.json> [tune]

The lowest confidence shown was chosen on the photos with an even row number (tune). The score is from the others.

Avenure shows up to four names. Those it is surer of are already in the meal, the others are added with a tap. A suggestion counts as right if it names the dish or what the dish plainly
is ("pie" for apple pie, "salad" for Caesar salad). The table was written before the first run. A dash marks dishes for which
Apple's classifier has no fitting name; they stay in the total, because the person sees no right answer there either."""
import collections
import json
import subprocess
import sys
from pathlib import Path

RIGHT = {k: set(v.split("|")) - {"-"} for k, v in (line.split(": ") for line in """apple_pie: pie
baby_back_ribs: beef
baklava: -
beef_carpaccio: beef
beef_tartare: beef
beet_salad: salad
beignets: donut
bibimbap: rice
bread_pudding: pudding
breakfast_burrito: burrito
bruschetta: bread
caesar_salad: salad
cannoli: -
caprese_salad: salad
carrot_cake: cake
ceviche: -
cheesecake: cheesecake|cake
cheese_plate: cheese
chicken_curry: curry
chicken_quesadilla: quesadilla
chicken_wings: fried chicken|grilled chicken
chocolate_cake: cake|chocolate
chocolate_mousse: chocolate|pudding
churros: -
clam_chowder: soup
club_sandwich: sandwich
crab_cakes: crab
creme_brulee: pudding
croque_madame: sandwich
cup_cakes: cupcake|cake
deviled_eggs: egg
donuts: donut
dumplings: dumpling
edamame: bean|green beans
eggs_benedict: egg
escargots: -
falafel: falafel
filet_mignon: steak|beef
fish_and_chips: fries
foie_gras: -
french_fries: fries
french_onion_soup: soup
french_toast: bread
fried_calamari: -
fried_rice: rice
frozen_yogurt: yogurt|ice cream
garlic_bread: bread
gnocchi: pasta
greek_salad: salad
grilled_cheese_sandwich: sandwich
grilled_salmon: salmon
guacamole: guacamole
gyoza: dumpling
hamburger: hamburger
hot_and_sour_soup: soup
hot_dog: hot dog
huevos_rancheros: egg|fried egg
hummus: hummus
ice_cream: ice cream
lasagna: pasta
lobster_bisque: soup
lobster_roll_sandwich: sandwich|lobster
macaroni_and_cheese: pasta
macarons: cookie
miso_soup: soup
mussels: shellfish
nachos: nachos
omelette: omelet
onion_rings: onion
oysters: oyster|shellfish
pad_thai: -
paella: paella|rice
pancakes: pancake
panna_cotta: pudding
peking_duck: -
pho: soup|ramen
pizza: pizza
pork_chop: -
poutine: fries
prime_rib: beef|steak
pulled_pork_sandwich: sandwich
ramen: ramen|soup
ravioli: pasta
red_velvet_cake: cake
risotto: risotto|rice
samosa: samosa
sashimi: sushi|salmon|tuna
scallops: shellfish
seaweed_salad: salad
shrimp_and_grits: -
spaghetti_bolognese: spaghetti|pasta
spaghetti_carbonara: spaghetti|pasta
spring_rolls: -
steak: steak|beef
strawberry_shortcake: cake|strawberry
sushi: sushi
tacos: taco
takoyaki: -
tiramisu: cake
tuna_tartare: tuna
waffles: waffle""".splitlines())}

HERE, folder = Path(__file__).resolve().parent, Path(sys.argv[1])
names = json.loads((folder / "names.json").read_text())
assert set(names) == set(RIGHT)
photos = sorted(p for p in folder.glob("*.jpg") if int(p.stem[4:]) % 2 == (sys.argv[2:] != ["tune"]))
subprocess.run(["swift", "build", "-c", "release", "-q", "--package-path", HERE / "tools"], check=True)
out = subprocess.run([HERE / "tools/.build/release/food"], input="".join(f"{p}\n" for p in photos), capture_output=True, text=True, check=True).stdout
rows = [json.loads(line) for line in out.splitlines()]
assert len(rows) == len(photos)
count, dish = collections.Counter(), collections.defaultdict(list)
for p, r in zip(photos, rows, strict=True):
    name = names[int(p.name[:3])]
    shown = r["foods"] + r["maybe"]
    right = bool(RIGHT[name] & set(shown))
    count["right"] += right
    count["first is right"] += bool(shown) and shown[0] in RIGHT[name]
    count["only wrong names"] += bool(shown) and not right
    count["no name offered"] += not shown
    count["right name already in the meal"] += bool(RIGHT[name] & set(r["foods"]))
    count["only wrong names already in the meal"] += bool(r["foods"]) and not RIGHT[name] & set(r["foods"])
    count["dish has a fitting name"] += bool(RIGHT[name])
    dish[name].append(right)
ms = sorted(r["ms"] for r in rows)
print(json.dumps({"photos": len(rows), "dishes": len(dish), "percent": {k: round(100 * v / len(rows), 1) for k, v in count.items()},
                  "right_where_a_name_exists_percent": round(100 * count["right"] / count["dish has a fitting name"], 1),
                  "ms": {"p50": round(ms[len(ms) // 2], 1), "p95": round(ms[int(.95 * len(ms))], 1)},
                  "right_by_dish": {k: f"{sum(v)} of {len(v)}" for k, v in sorted(dish.items(), key=lambda x: (-sum(x[1]), x[0]))}}, indent=1))
