#!/usr/bin/env python3
"""Builds AvenureKit's small offline food table from the Canadian Nutrient File (Health Canada, Open Government
Licence - Canada). Values are per 100 g, exactly as published. Run again only to change the list."""
import json, pathlib, urllib.request
from concurrent.futures import ThreadPoolExecutor

API = "https://food-nutrition.canada.ca/api/canadian-nutrient-file"
OUT = pathlib.Path(__file__).parent.parent / "AvenureKit/Sources/AvenureKit/Resources/foods.json"
NUTRIENTS = {208: "energy", 203: "protein", 205: "carbohydrate", 204: "fat", 269: "sugar", 291: "fibre", 307: "sodium"}
# id: (CNF code, name shown, usual portion in grams, photo labels it answers to)
FOODS = {
    "rice": (4523, "Cooked rice", 150, ["rice"]), "brown_rice": (4497, "Cooked brown rice", 150, []),
    "yogurt": (6961, "Yogurt", 120, ["yogurt"]), "greek_yogurt": (7469, "Greek yogurt", 170, []), "pepper": (2484, "Peppers", 80, ["pepper"]),
    "green_pepper": (2413, "Green pepper", 80, []), "onion": (2401, "Onion", 40, ["onion"]), "tomato": (2460, "Tomato", 80, ["tomato"]),
    "canned_tomato": (4736, "Crushed tomatoes", 120, []), "spinach": (2213, "Spinach", 100, ["spinach"]), "kidney_beans": (6366, "Kidney beans", 150, ["bean"]),
    "lentils": (3393, "Cooked lentils", 200, []), "mung_dry": (3297, "Dry mung beans", 50, []), "chickpeas": (3390, "Chickpeas", 130, []),
    "besan": (4886, "Chickpea flour", 40, []), "whole_wheat": (4500, "Whole-wheat flour", 40, []), "roti": (7250, "Roti", 45, []),
    "naan": (6606, "Naan", 90, ["naan"]), "tortilla": (7258, "Whole-wheat tortilla", 60, []), "corn_tortilla": (3997, "Corn tortilla", 25, []),
    "oil": (451, "Oil", 5, []), "olive_oil": (422, "Olive oil", 5, []), "butter": (118, "Butter", 5, ["butter"]),
    "egg": (125, "Egg", 50, []), "cooked_egg": (133, "Scrambled egg", 100, ["omelet", "scrambled eggs", "fried egg", "egg"]),
    "chicken": (842, "Chicken breast, roasted", 120, ["grilled chicken"]), "chicken_raw": (853, "Chicken thigh, raw", 150, []),
    "cucumber": (2363, "Cucumber", 80, ["cucumber"]), "feta": (108, "Feta", 40, []), "olives": (1613, "Olives", 30, []),
    "lettuce": (2116, "Romaine lettuce", 60, ["lettuce", "salad"]), "avocado": (1511, "Avocado", 70, ["avocado"]),
    "salmon": (3183, "Salmon, baked", 120, ["salmon"]), "soy_sauce": (3403, "Soy sauce", 10, []), "nori": (2499, "Dried nori", 3, []),
    "beef": (2692, "Ground beef, baked", 100, ["beef", "meatball"]),
    "corn": (2068, "Corn", 80, ["corn"]), "carrot": (2380, "Carrot", 60, ["carrot"]), "cabbage": (2361, "Cabbage", 60, []),
    "zucchini": (2225, "Zucchini", 80, ["zucchini"]), "potato": (2422, "Boiled potato", 150, ["potato"]), "broccoli": (2375, "Broccoli", 80, ["broccoli"]),
    "peas": (2410, "Green peas", 80, ["pea"]), "mushroom": (2399, "Mushrooms", 60, ["mushroom"]), "garlic": (2394, "Garlic", 5, ["garlic"]),
    "ginger": (2091, "Ginger", 5, []), "coriander": (2067, "Fresh coriander", 5, []), "lemon_juice": (1589, "Lemon juice", 10, []),
    "chilli": (4860, "Green chilli", 5, []), "curry_powder": (183, "Curry spices", 3, []),
    "semolina": (4478, "Semolina", 40, []), "milk": (61, "2% milk", 250, []), "granola": (1222, "Granola", 40, []),
    "oats": (4421, "Rolled oats", 40, []), "honey": (4294, "Honey", 10, ["honey"]), "blueberry": (1705, "Blueberries", 50, ["blueberry"]),
    "raspberry": (1747, "Raspberries", 50, ["raspberry"]), "strawberry": (1749, "Strawberries", 80, ["strawberry"]),
    "banana": (1704, "Banana", 118, ["banana"]), "mango": (1603, "Mango", 150, ["mango"]), "pineapple": (1734, "Pineapple", 120, ["pineapple"]),
    "watermelon": (1691, "Watermelon", 250, ["watermelon"]), "almonds": (2534, "Almonds", 28, ["almond"]), "cashews": (5709, "Cashews", 28, []),
    "bread": (4066, "White bread", 60, ["white bread", "bread"]), "pasta": (4464, "Cooked pasta", 200, ["pasta", "spaghetti"]),
    "pizza": (6425, "Cheese pizza", 200, ["pizza"]), "samosa": (6751, "Vegetable samosa", 80, ["samosa"]), "hummus": (4870, "Hummus", 60, ["hummus"]),
    "falafel": (3339, "Falafel", 70, ["falafel"]), "tofu": (4911, "Tofu", 120, []), "quinoa": (5917, "Cooked quinoa", 150, ["quinoa"]),
    "cheddar": (119, "Cheddar cheese", 30, ["cheese"]), "pancake": (3935, "Pancake", 110, ["pancake"]), "waffle": (4000, "Waffle", 75, ["waffle"]),
    "croissant": (3882, "Croissant", 60, ["croissant"]), "popcorn": (4110, "Popcorn", 20, ["popcorn"]), "coffee": (2873, "Coffee", 240, ["coffee"]),
    "tea": (2909, "Tea", 240, ["tea"]), "taco_shell": (3994, "Taco shell", 13, []), "burrito": (4593, "Beef burrito", 220, ["burrito"]),
    "hot_noodles": (4459, "Chow mein noodles", 45, []), "rice_noodles": (4874, "Cooked rice noodles", 180, []),
    "chocolate_chip_cookie": (4010, "Chocolate chip cookie", 30, ["chocolate chip cookie", "cookie"]), "burger": (4634, "Hamburger", 110, ["hamburger"]),
}

def get(path):
    req = urllib.request.Request(f"{API}/{path}&lang=en&type=json", headers={"User-Agent": "Avenure/0.1"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)

names = {f["food_code"]: f["food_description"] for f in get("food/?x=1")}

def row(entry):
    key, (code, name, portion, labels) = entry
    v = {NUTRIENTS[n["nutrient_name_id"]]: round(n["nutrient_value"], 2) for n in get(f"nutrientamount/?id={code}")
         if n["nutrient_name_id"] in NUTRIENTS and n["nutrient_value"] is not None}
    assert "energy" in v, (key, code)
    return {"key": key, "code": code, "source": "Canadian Nutrient File", "name": name, "sourceName": names[code], "standIn": False,
            "portion": portion, "labels": labels, "per100g": v}

# Neither file has a measured entry for plain paneer. USDA's queso fresco (FoodData Central 172223) is the closest: a fresh,
# acid-set, pressed milk cheese. It is salted and paneer isn't, so sodium is left unknown. The app labels it an estimate.
PANEER = {"key": "paneer", "code": 172223, "source": "USDA FoodData Central", "name": "Paneer", "sourceName": "Cheese, fresh, queso fresco",
          "standIn": True, "portion": 120, "labels": [],
          "per100g": {"energy": 299, "protein": 18.1, "carbohydrate": 2.98, "fat": 23.8, "sugar": 2.32, "fibre": 0}}
with ThreadPoolExecutor(6) as pool:
    out = [PANEER, *pool.map(row, FOODS.items())]
OUT.write_text(json.dumps(out, indent=1, ensure_ascii=False, sort_keys=True) + "\n")
print(len(out), "foods")
