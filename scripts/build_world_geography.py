"""Build the compact GeoNames city index and timezone polygons used by Vouser.

Inputs:
- GeoNames cities15000.zip and admin1CodesASCII.txt (CC BY 4.0)
- Timezone Boundary Builder timezones.geojson.zip (ODbL)
"""

import argparse
import json
import struct
from pathlib import Path
from zipfile import ZipFile

SCALE = 10_000
TOLERANCE = 10


def city_catalog(cities_path, subdivisions_path):
    subdivisions = {}
    with subdivisions_path.open(encoding="utf-8") as rows:
        for line in rows:
            code, name, *_ = line.rstrip("\n").split("\t")
            subdivisions[code] = name

    records = []
    with ZipFile(cities_path) as archive, archive.open("cities15000.txt") as rows:
        for raw in rows:
            fields = raw.decode("utf-8").rstrip("\n").split("\t")
            name, ascii_name, alternate_names = fields[1:4]
            latitude, longitude = map(float, fields[4:6])
            country, admin = fields[8], fields[10]
            population, zone = int(fields[14] or "0"), fields[17]
            aliases = sorted(set(alternate_names.split(",") + [ascii_name]) - {"", name})
            records.append([
                name, country, subdivisions.get(f"{country}.{admin}", ""),
                round(latitude, 5), round(longitude, 5), zone, population, aliases,
            ])
    return records


def simplify(points, tolerance):
    if len(points) < 5:
        return points

    marked = {0, len(points) - 1}
    upcoming = [(0, len(points) - 1)]
    threshold = tolerance * tolerance
    while upcoming:
        first, last = upcoming.pop()
        ax, ay = points[first]
        bx, by = points[last]
        dx, dy = bx - ax, by - ay
        length = dx * dx + dy * dy
        farthest, distance_squared = None, threshold
        for index in range(first + 1, last):
            x, y = points[index]
            px, py = x - ax, y - ay
            dot = px * dx + py * dy
            if length == 0 or dot <= 0:
                distance = px * px + py * py
            elif dot >= length:
                distance = (x - bx) ** 2 + (y - by) ** 2
            else:
                distance = (px * dy - py * dx) ** 2 / length
            if distance > distance_squared:
                farthest, distance_squared = index, distance
        if farthest is not None:
            marked.add(farthest)
            upcoming.extend([(first, farthest), (farthest, last)])

    result = [points[i] for i in sorted(marked)]
    return result if len(result) >= 3 else points


def ring_positions(points):
    quantized = []
    for longitude, latitude, *_ in points:
        position = round(longitude * SCALE), round(latitude * SCALE)
        if not quantized or position != quantized[-1]:
            quantized.append(position)
    if quantized and quantized[0] == quantized[-1]:
        quantized.pop()
    return simplify(quantized, TOLERANCE)


def timezone_catalog(zones_path, output):
    with ZipFile(zones_path) as archive:
        name, = (name for name in archive.namelist() if name.endswith(".json") or name.endswith(".geojson"))
        with archive.open(name) as data:
            features = json.load(data)["features"]

    ids = sorted({feature["properties"]["tzid"] for feature in features})
    indexes = {key: index for index, key in enumerate(ids)}
    with output.open("wb") as out:
        out.write(b"VTZ1")
        out.write(struct.pack("<H", len(ids)))
        for identifier in ids:
            encoded = identifier.encode("utf-8")
            out.write(struct.pack("<H", len(encoded)))
            out.write(encoded)
        count_position = out.tell()
        out.write(b"\0" * 4)
        count = 0
        for feature in features:
            zone = indexes[feature["properties"]["tzid"]]
            geometry = feature["geometry"]
            if geometry["type"] == "Polygon":
                polygons = [geometry["coordinates"]]
            elif geometry["type"] == "MultiPolygon":
                polygons = geometry["coordinates"]
            else:
                raise ValueError(f"Unknown geometry {geometry['type']}")
            for polygon in polygons:
                outer = ring_positions(polygon[0])
                if len(set(outer)) < 3:
                    continue
                holes = [ring for hole in polygon[1:] if len(set(ring := ring_positions(hole))) >= 3]
                lng, lat = zip(*outer)
                out.write(struct.pack("<HH4i", zone, len(holes) + 1, min(lng), min(lat), max(lng), max(lat)))
                for ring in [outer, *holes]:
                    out.write(struct.pack("<I", len(ring)))
                    out.write(b"".join(struct.pack("<ii", *point) for point in ring))
                count += 1
        out.seek(count_position)
        out.write(struct.pack("<I", count))
    return len(ids), count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cities", type=Path, required=True)
    parser.add_argument("--subdivisions", type=Path, required=True)
    parser.add_argument("--zones", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path("Vouser/GeoData"))
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    cities = city_catalog(args.cities, args.subdivisions)
    with (args.output / "WorldCities.json").open("w", encoding="utf-8") as out:
        json.dump(cities, out, ensure_ascii=False, separators=(",", ":"))
    zone_count, polygon_count = timezone_catalog(args.zones, args.output / "WorldTimeZones.bin")
    print(f"{len(cities):,} cities, {zone_count:,} IDs, {polygon_count:,} timezone polygons")


if __name__ == "__main__":
    main()
