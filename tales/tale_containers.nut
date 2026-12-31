// mode: menu
// mods: mod_msu
// The order MSU's containers keyed by objects are gone through in: the keys' content, not when they were made.
test("containers keyed by objects go in the order of the keys' content", function (t) {
    local made = {};
    foreach (id in ["c", "a", "d", "b"]) made[id] <- {ID = id};
    local ids = @(keys) keys.map(@(k) k.ID);
    local container = ::MSU.Class.WeightedContainer(["d", "a", "b", "c"].map(@(id) [id == "d" ? 2 : 1, made[id]]));
    local seen = [];
    foreach (key, weight in container) seen.push(key.ID + weight);
    t.eq(seen, ["a1", "b1", "c1", "d2"], "foreach");
    t.eq(ids(::MSU.Table.keys(container.Table)), ["a", "b", "c", "d"], "keys");
    t.eq(::MSU.Table.values(container.Table), [1.0, 1.0, 1.0, 2.0], "values");
    t.eq(::MSU.Table.rand({x = 5}), ["x", 5], "rand");
});
