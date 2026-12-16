const c = @import("napi");
const js = @import("../common/js.zig");
const pkmn = @import("../pkmn.zig");
const std = @import("std");

const assert = std.debug.assert;

pub fn register(env: c.napi_env) c.napi_value {
    const object = js.Object.init(env);
    const properties = [_]c.napi_property_descriptor{
        js.Property.init("options", .{ .value = options(env) }),
        js.Property.init("bindings", .{ .value = bindings(env) }),
    };
    assert(c.napi_define_properties(env, object, properties.len, &properties) == c.napi_ok);
    return object;
}

fn options(env: c.napi_env) c.napi_value {
    const object = js.Object.init(env);
    const properties = [_]c.napi_property_descriptor{
        js.Property.init("showdown", .{ .value = js.Boolean.init(env, pkmn.options.showdown) }),
        js.Property.init("log", .{ .value = js.Boolean.init(env, pkmn.options.log) }),
        js.Property.init("chance", .{ .value = js.Boolean.init(env, pkmn.options.chance) }),
        js.Property.init("calc", .{ .value = js.Boolean.init(env, pkmn.options.calc) }),
        js.Property.init("desyncs", .{ .value = js.Boolean.init(env, pkmn.options.desyncs) }),
    };
    assert(c.napi_define_properties(env, object, properties.len, &properties) == c.napi_ok);
    return object;
}

fn bindings(env: c.napi_env) c.napi_value {
    const array = js.Array.init(env, .{ .length = 1 });
    js.Array.set(env, array, 0, bind(env, pkmn.gen1));
    return array;
}

fn bind(env: c.napi_env, gen: anytype) c.napi_value {
    const choices_size: u32 = @intCast(gen.CHOICES_SIZE);
    const logs_size: u32 = @intCast(gen.LOGS_SIZE);
    const object = js.Object.init(env);
    const properties = [_]c.napi_property_descriptor{
        js.Property.init("CHOICES_SIZE", .{ .value = js.Number.init(env, choices_size) }),
        js.Property.init("LOGS_SIZE", .{ .value = js.Number.init(env, logs_size) }),
        js.Property.init("update", .{ .method = update(gen) }),
        js.Property.init("choices", .{ .method = choices(gen) }),
    };
    assert(c.napi_define_properties(env, object, properties.len, &properties) == c.napi_ok);
    return object;
}

fn update(gen: anytype) c.napi_callback {
    return struct {
        fn call(env: c.napi_env, info: c.napi_callback_info) callconv(.c) c.napi_value {
            var argc: usize = 4;
            var argv: [4]c.napi_value = undefined;
            assert(c.napi_get_cb_info(env, info, &argc, &argv, null, null) == c.napi_ok);
            assert(argc == 4);

            var data: ?*anyopaque = undefined;
            var len: usize = 0;
            assert(c.napi_get_typedarray_info(
                env,
                argv[0],
                null,
                &len,
                &data,
                null,
                null,
            ) == c.napi_ok);
            assert(len == @sizeOf(gen.State(gen.PRNG)));
            const state: *gen.State(gen.PRNG) = @ptrCast(@alignCast(data.?));

            assert(c.napi_get_typedarray_info(
                env,
                argv[1],
                null,
                &len,
                &data,
                null,
                null,
            ) == c.napi_ok);
            assert(len == @sizeOf(gen.Teams));
            const teams: *const gen.Teams = @ptrCast(@alignCast(data.?));

            const encoded = js.Number.get(env, argv[2], u16);
            const c1: pkmn.Choice = @fromBackingInt(@as(u8, @truncate(encoded)));
            const c2: pkmn.Choice = @fromBackingInt(@as(u8, @truncate(encoded >> 8)));

            if (!pkmn.options.log) {
                const result = state.update(teams, c1, c2, &gen.NULL) catch unreachable;
                return js.Number.init(env, @backingInt(result));
            }
            var vtype: c.napi_valuetype = undefined;
            assert(c.napi_typeof(env, argv[3], &vtype) == c.napi_ok);
            const result = switch (vtype) {
                c.napi_undefined, c.napi_null => state.update(teams, c1, c2, &gen.NULL),
                else => result: {
                    assert(c.napi_get_typedarray_info(
                        env,
                        argv[3],
                        null,
                        &len,
                        &data,
                        null,
                        null,
                    ) == c.napi_ok);
                    assert(len == gen.LOGS_SIZE);

                    const buf = @as([*]u8, @ptrCast(data.?))[0..gen.LOGS_SIZE];
                    var writer: pkmn.protocol.Writer = .{ .buffer = buf };
                    // TODO: extract out
                    var opts = pkmn.battle.options(
                        pkmn.protocol.FixedLog{ .writer = &writer },
                        gen.chance.NULL,
                        gen.calc.NULL,
                    );
                    break :result state.update(teams, c1, c2, &opts);
                },
            } catch unreachable;

            return js.Number.init(env, @backingInt(result));
        }
    }.call;
}

fn choices(gen: anytype) c.napi_callback {
    return struct {
        fn call(env: c.napi_env, info: c.napi_callback_info) callconv(.c) c.napi_value {
            var argc: usize = 3;
            var argv: [3]c.napi_value = undefined;
            assert(c.napi_get_cb_info(env, info, &argc, &argv, null, null) == c.napi_ok);
            assert(argc == 3);

            var data: ?*anyopaque = undefined;
            var len: usize = 0;
            assert(c.napi_get_typedarray_info(
                env,
                argv[0],
                null,
                &len,
                &data,
                null,
                null,
            ) == c.napi_ok);
            assert(len == @sizeOf(gen.State(gen.PRNG)));

            const state: *const gen.State(gen.PRNG) = @ptrCast(@alignCast(data.?));
            const encoded = js.Number.get(env, argv[1], u3);
            const player: pkmn.Player = @fromBackingInt(@as(u1, @truncate(encoded)));
            const request: pkmn.Choice.Type = @fromBackingInt(@as(u2, @truncate(encoded >> 1)));

            assert(c.napi_get_typedarray_info(
                env,
                argv[2],
                null,
                &len,
                &data,
                null,
                null,
            ) == c.napi_ok);
            assert(len == gen.CHOICES_SIZE);

            const out = @as([*]pkmn.Choice, @ptrCast(data.?))[0..gen.CHOICES_SIZE];
            const n = state.choices(player, request, out);
            return js.Number.init(env, n);
        }
    }.call;
}
