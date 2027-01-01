module TestCompelexProtoFile
using Test
using ProtoBuf
@eval $(Symbol("@il")) = $(Symbol("@invokelatest")) # macro alias

mktempdir() do tmpdir
    @testset "Translate and include complex proto files" begin
        for options in ((;), (parametrize_oneofs = true,))
            @testset "options = $options" begin
                @testset "google/protobuf/unittest.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("google/protobuf/unittest.proto", joinpath(@__DIR__, "test_protos"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "protobuf_unittest/protobuf_unittest.jl")) isa Module
                    end
                end

                @testset "google/protobuf/unittest_proto3.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("google/protobuf/unittest_proto3.proto", joinpath(@__DIR__, "test_protos"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "proto3_unittest/proto3_unittest.jl")) isa Module
                    end
                end

                @testset "google/protobuf/unittest_well_known_types.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("google/protobuf/unittest_well_known_types.proto", joinpath(@__DIR__, "test_protos"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "protobuf_unittest/protobuf_unittest.jl")) isa Module
                    end
                end

                @testset "datasets/google_message3/benchmark_message3.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("datasets/google_message3/benchmark_message3.proto", joinpath(@__DIR__, "test_protos/benchmarks"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "benchmarks/google_message3/google_message3.jl")) isa Module
                    end
                end

                @testset "datasets/google_message4/benchmark_message4.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("datasets/google_message4/benchmark_message4.proto", joinpath(@__DIR__, "test_protos/benchmarks"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "benchmarks/google_message4/google_message4.jl")) isa Module
                    end
                end

                @testset "google/protobuf/test_message_proto2.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("google/protobuf/test_messages_proto2.proto", joinpath(@__DIR__, "test_protos"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "protobuf_test_messages/protobuf_test_messages.jl")) isa Module
                    end
                end

                @testset "google/protobuf/test_message_proto3.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("google/protobuf/test_messages_proto3.proto", joinpath(@__DIR__, "test_protos"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "protobuf_test_messages/protobuf_test_messages.jl")) isa Module
                    end
                end

                @testset "google/protobuf/unittest_custom_options.proto" begin
                    @testset "translate source" begin
                        @test isnothing(protojl("google/protobuf/unittest_custom_options.proto", joinpath(@__DIR__, "test_protos"), tmpdir; options...))
                    end
                    @testset "include generated" begin
                        @test include(joinpath(tmpdir, "protobuf_unittest/protobuf_unittest.jl")) isa Module
                    end
                end

                @testset "google/protobuf/complex_dependencies/*" begin
                    @testset "translate source" begin
                        test_dir = "test_protos/google/protobuf/complex_dependencies"
                        @test isnothing(protojl(
                            ["da.proto","g.proto","c.proto","d.proto","e.proto"],
                            joinpath(@__DIR__,test_dir),
                            tmpdir;
                            options...
                         ))
                    end
                    @testset "include generated" begin
                        let _mod = Module(gensym())
                            Base.include(_mod, joinpath(tmpdir, "test/test.jl"))
                            test = @il(_mod.test)
                            @test test isa Module
                            @test @il(@il(test.da).A) isa Type
                            @test @il(@il(test.c).C) isa Type
                            @test @il(@il(test.d).D) isa Type
                            @test @il(@il(@il(test.test2).e).Ef) isa Type
                            @test @il(@il(@il(test.test2).g).G) isa Type
                        end
                    end
                end
            end
        end
    end
end
end

module TestComplexMessage
using Test
using ProtoBuf
using BufferedStreams

function encoded_bytes(input)
    e = ProtoEncoder(IOBuffer())
    encode(e, input)
    return take!(e.io)
end

function roundtrip_iobuffer(input, f_in=identity, f_out=identity)
    io = IOBuffer()
    e = ProtoEncoder(f_in(io))
    encode(e, input)
    seekstart(io)
    d = ProtoDecoder(f_out(io))
    return decode(d, OmniMessage)
end

function roundtrip_iobuffer_maxsize(input, f_in=identity, f_out=identity)
    protosize = ProtoBuf._encoded_size(input)
    buf = zeros(UInt8, protosize)

    wio = IOBuffer(buf, read=false, write=true, maxsize=protosize)
    e = ProtoEncoder(f_in(wio))

    encoded = encode(e, input)

    @assert sizeof(wio.data) == sizeof(buf)
    rio = IOBuffer(wio.data, read=true, write=false)
    d = ProtoDecoder(f_out(rio))

    @test encoded == protosize
    return decode(d, OmniMessage)
end

function roundtrip_iostream(input, f_in=identity, f_out=identity)
    (path, io) = mktemp()
    e = ProtoEncoder(f_in(io))
    encode(e, input)
    close(io)
    io = f_out(open(path, "r"))
    d = ProtoDecoder(io)
    out = decode(d, OmniMessage)
    close(io)
    return out
end

function test_by_field(a, b)
    @testset "$(typeof(a))" begin
        _test_by_field(a, b)
    end
end

function _test_by_field(a, b, name=string(typeof(a)))
    N = fieldcount(typeof(a))
    (N == 0 || a isa AbstractDict || a isa AbstractVector) && return (@testset "$name" begin @test a == b end)
    for (i, n) in zip(1:N, fieldnames(typeof(a)))
        absname = string(name, ".", String(n))
        _test_by_field(getfield(a, i), getfield(b, i), absname)
    end
end

@testset "Translate and roundtrip a complex message" begin
    tmpdir = mktempdir()
    protojl("complex_message.proto", joinpath(@__DIR__, "test_protos/"), tmpdir, always_use_modules=false, parametrize_oneofs=true);
    include(joinpath(tmpdir, "complex_message_pb.jl"))

    msg = OmniMessage(
        UInt8[0xff],
        "S",
        typemax(UInt32),
        typemax(UInt64),
        typemax(Int32),
        typemax(Int64),
        true,
        typemax(Int32),
        typemax(Int64),
        TestEnum.OTHER,
        typemax(Int32),
        typemax(Int64),
        typemax(UInt32),
        typemax(UInt64),
        EmptyMessage(),
        NonEmptyMessage(typemax(UInt32), NonEmptyMessage(typemax(UInt32), nothing, OneOf(:y, 1), nothing), OneOf(:y, 2), nothing),
        OneOf(:oneof_uint32_field, typemax(UInt32)),

        [UInt8[0xff]],
        ["S"],
        [typemax(UInt32)],
        [typemax(UInt64)],
        [typemax(Int32)],
        [typemax(Int64)],
        [true],
        [typemax(Int32)],
        [typemax(Int64)],
        [TestEnum.OTHER],
        [typemax(Int32)],
        [typemax(Int64)],
        [typemax(UInt32)],
        [typemax(UInt64)],
        [EmptyMessage()],
        [
            NonEmptyMessage(typemax(UInt32), NonEmptyMessage(typemax(UInt32), nothing, OneOf(:y, 3), nothing), OneOf(:y, 4), nothing),
            NonEmptyMessage(typemax(UInt32), NonEmptyMessage(typemax(UInt32), nothing, OneOf(:y, 3), nothing), OneOf(:y, 4), CoRecursiveMessage(nothing)),
        ],

        Dict("K" => UInt8[0xff]),
        Dict("K" => "S"),
        Dict("K" => typemax(UInt32)),
        Dict("K" => typemax(UInt64)),
        Dict("K" => typemax(Int32)),
        Dict("K" => typemax(Int64)),
        Dict("K" => true),
        Dict("K" => typemax(Int32)),
        Dict("K" => typemax(Int64)),
        Dict("K" => TestEnum.OTHER),
        Dict("K" => typemax(Int32)),
        Dict("K" => typemax(Int64)),
        Dict("K" => typemax(UInt32)),
        Dict("K" => typemax(UInt64)),
        Dict("K" => EmptyMessage()),
        Dict(
            "K1" => NonEmptyMessage(typemax(UInt32), NonEmptyMessage(typemax(UInt32), nothing, OneOf(:y, 5), nothing), OneOf(:y, 6), nothing),
            "K2" => NonEmptyMessage(typemax(UInt32), NonEmptyMessage(typemax(UInt32), nothing, OneOf(:y, 5), nothing), OneOf(:y, 6), CoRecursiveMessage(nothing)),

        ),

        Dict(typemax(UInt32) => "V"),
        Dict(typemax(UInt64) => "V"),
        Dict(typemax(Int32) => "V"),
        Dict(typemax(Int64) => "V"),
        Dict(true => "V"),
        Dict(typemax(Int32) => "V"),
        Dict(typemax(Int64) => "V"),
        Dict(typemax(Int32) => "V"),
        Dict(typemax(Int64) => "V"),
        Dict(typemax(UInt32) => "V"),
        Dict(typemax(UInt64) => "V"),

        typemax(Float32),
        typemax(Float64),
        [typemax(Float32)],
        [typemax(Float64)],
        Dict("K" => typemax(Float32)),
        Dict("K" => typemax(Float64)),

        var"OmniMessage.Group"(Int32(42)),
        [var"OmniMessage.Repeated_group"(Int32(43))],

        Float32(-0.0), # Checks that -0.0 is serialized and not confused with the 0.0 default value
        Float64(-0.0),
    )

    @testset "IOBuffer" begin
        test_by_field(roundtrip_iobuffer(msg), msg)
    end
    @testset "IOBuffer preallocated" begin
        test_by_field(roundtrip_iobuffer_maxsize(msg), msg)
    end
    @testset "IOStream" begin
        test_by_field(roundtrip_iostream(msg), msg)
    end

    @testset "Duplicated messages" begin
        io = IOBuffer()
        e = ProtoEncoder(io)
        encode(e, 1, DuplicatedInnerMessage(UInt32(42), UInt32[1, 2], DuplicatedMessage(DuplicatedInnerMessage(UInt32(42), UInt32[1, 2], nothing))))
        encode(e, 1, DuplicatedInnerMessage(UInt32(43), UInt32[3, 4], DuplicatedMessage(DuplicatedInnerMessage(UInt32(43), UInt32[5, 6], nothing))))
        seekstart(io)
        x = decode(ProtoDecoder(io), DuplicatedMessage)
        test_by_field(x, DuplicatedMessage(DuplicatedInnerMessage(UInt32(43), UInt32[1, 2, 3, 4], DuplicatedMessage(DuplicatedInnerMessage(UInt32(43), UInt32[1, 2, 5, 6], nothing)))))
    end

    @testset "Groups use the same wire format as Google's protobuf" begin
        # Bytes from Python google.protobuf: optional group Group = 82 {a: 42}, repeated group Repeated_group = 83 [{a: 43}]
        google = [0x93, 0x05, 0x08, 0x2a, 0x94, 0x05, 0x9b, 0x05, 0x08, 0x2b, 0x9c, 0x05]
        x = decode(ProtoDecoder(IOBuffer(google)), OmniMessage)
        @test x.group == var"OmniMessage.Group"(Int32(42))
        @test x.repeated_group == [var"OmniMessage.Repeated_group"(Int32(43))]
        @test encoded_bytes(x) == google
        @test ProtoBuf._encoded_size(x) == length(google)
        @test isempty(encoded_bytes(decode(ProtoDecoder(IOBuffer()), OmniMessage)))

        # A stream cannot backpatch the length of an embedded message.
        mktemp() do _, io
            encode(ProtoEncoder(io), 1, x)
            @test read(seekstart(io)) == [0x0a; 0x0c; google]
        end

        # GroupOneof(pick = G(x = 7))
        google = [0x13, 0x18, 0x07, 0x14]
        y = decode(ProtoDecoder(IOBuffer(google)), GroupOneof)
        @test y.pick == OneOf(:g, var"GroupOneof.pick.G"(Int32(7)))
        @test encoded_bytes(y) == google
        @test ProtoBuf._encoded_size(y) == length(google)
        @test decode(ProtoDecoder(IOBuffer([0x13, 0x18, 0x07, 0x04])), GroupOneof) == y
        @test_throws "Expected END_GROUP for field 2" decode(ProtoDecoder(IOBuffer([0x13, 0x18, 0x07, 0x1c])), GroupOneof)
        @test_throws "Expected END_GROUP for field 82" decode(ProtoDecoder(IOBuffer([0x93, 0x05, 0x9c, 0x05])), OmniMessage)
        @test_throws "Expected END_GROUP for field 83" decode(ProtoDecoder(IOBuffer([0x9b, 0x05, 0x94, 0x05])), OmniMessage)
        @test_throws EOFError decode(ProtoDecoder(IOBuffer([0x13, 0x18, 0x07])), GroupOneof)
        # A different wire type on the same field number is not a group.
        @test isnothing(decode(ProtoDecoder(IOBuffer([0x10, 0x01])), GroupOneof).pick)
    end
end
end

module TestMappingStruct
using Test
using ProtoBuf

@testset "Roundtrip a dictionary mapping" begin
    tmpdir = mktempdir()
    protojl("pair_struct.proto", joinpath(pkgdir(ProtoBuf), "test", "test_protos"), tmpdir, always_use_modules=false, parametrize_oneofs=true);
    include(joinpath(tmpdir, "pair_struct_pb.jl"))

    function encode_bytes(msg)
        io = IOBuffer()
        e = PB.ProtoEncoder(io)
        PB.encode(e, msg)
        return take!(io)
    end

    function decode_bytes(::Type{T}, bytes) where {T}
        io = IOBuffer(bytes)
        d = PB.ProtoDecoder(io)
        return PB.decode(d, T)
    end

    test_dictionary = Dict{String, Int64}(
        "field1"=>1,
        "field2"=>-5,
        "field3"=>120,
    )

    dict_message = Map(test_dictionary)
    pairs_message = Pairs([ProtoPair(k, v) for (k, v) in test_dictionary])

    encoded_dict = encode_bytes(dict_message)
    encoded_pairs = encode_bytes(pairs_message)

    decoded_dict = decode_bytes(Map, encoded_pairs)
    decoded_pairs = decode_bytes(Pairs, encoded_dict)

    @test encoded_dict == encoded_pairs

    @test typeof(dict_message) == typeof(decoded_dict)
    @test dict_message.map_field == decoded_dict.map_field

    @test typeof(pairs_message) == typeof(decoded_pairs)
    @test pairs_message.map_field == decoded_pairs.map_field
end
end

@testset "Avoid include duplications" begin
    mktempdir() do dir
        protojl(
            ["test_project.proto", "sub_A/sub_A.proto"], 
            [joinpath(pkgdir(ProtoBuf), "test", "test_protos", "test_project")], 
            dir
        )
        filestr = read(joinpath(dir, "test_project", "sub_A", "sub_A.jl"), String)

        # We specified `sub_A/sub_A.proto` above,
        # but also import sub_A from `test_project.proto`. This has 
        # previously been internally been handled with both / and \\ as
        # file separators, causing a duplicated include. We check that
        # we only get one include statement. 
        # The test just searches for "sub_A_pb.jl", in case 
        # includes would have formatting differences for some reason. 
        @test length(findall("sub_A_pb.jl", filestr)) == 1
    end
end 
module TestNonPackageImports
using Test
using ProtoBuf

# Protos without a `package` statement are generated as sibling modules, and the importing
# module has to be able to load the generated code.
function roundtrip(m)
    Main, Sub = m.Main, m.sub_pb.Sub
    io = IOBuffer()
    ProtoBuf.encode(ProtoEncoder(io), Main(Sub(5)))
    return ProtoBuf.decode(ProtoDecoder(IOBuffer(take!(io))), Main) == Main(Sub(5))
end

@testset "Proto without package imports another proto without package" begin
    mktempdir() do dir
        indir = joinpath(dir, "in")
        outdir = joinpath(dir, "out")
        mkpath(indir)
        mkpath(outdir)
        write(joinpath(indir, "sub.proto"), "syntax = \"proto3\";\nmessage Sub { int64 x = 1; }\n")
        write(joinpath(indir, "main.proto"), "syntax = \"proto3\";\nimport \"sub.proto\";\nmessage Main { Sub s = 1; }\n")
        protojl(["main.proto", "sub.proto"], indir, outdir)
        m = include(joinpath(outdir, "main_pb.jl"))
        @test Base.invokelatest(roundtrip, m)
    end
end

@testset "Imported package named Base coexists with scalar fields" begin
    mktempdir() do dir
        write(joinpath(dir, "types.proto"), """
            syntax = "proto3";
            package Base;
            message String { int32 x = 1; }
            """)
        write(joinpath(dir, "wrapper.proto"), """
            syntax = "proto3";
            import "types.proto";
            message Wrapper { Base.String item = 1; string plain = 2; }
            """)
        protojl("wrapper.proto", dir, dir)
        m = include(joinpath(dir, "wrapper_pb.jl"))
        Base.invokelatest(m) do m
            msg = m.Wrapper(m.Base.String(2), "plain")
            io = IOBuffer()
            ProtoBuf.encode(ProtoEncoder(io), msg)
            decoded = ProtoBuf.decode(ProtoDecoder(seekstart(io)), m.Wrapper)
            @test decoded.item.x === Int32(2)
            @test decoded.plain == "plain"
        end
    end
end
end # module

module TestRecursiveFieldConstructors
using Test
using Aqua
using ProtoBuf

@testset "Constructors for optional forward references" begin
    for parametrize_oneofs in (false, true)
        mktempdir() do dir
            file = "cycle$(parametrize_oneofs)"
            write(joinpath(dir, file * ".proto"), """
                syntax = "proto3";
                message A { B b = 1; oneof detail { int32 label = 2; } }
                message B { A a = 1; }
                message Collection { repeated Element children = 1; Element favorite = 2; }
                message Element { Collection owner = 1; oneof detail { string name = 2; } }
                """)
            protojl(file * ".proto", dir, dir; parametrize_oneofs)
            m = include(joinpath(dir, file * "_pb.jl"))
            Base.invokelatest(m) do m
                Aqua.test_unbound_args(m)
                stub = Base.typename(m.A).wrapper
                @test stub(nothing, nothing) isa m.A
                value = stub(m.B(nothing), OneOf(:label, Int32(3)))
                @test value isa m.A
                io = IOBuffer()
                ProtoBuf.encode(ProtoEncoder(io), value)
                decoded = ProtoBuf.decode(ProtoDecoder(seekstart(io)), m.A)
                @test decoded.b.a === nothing
                @test decoded.detail[] === Int32(3)

                child = m.Element(nothing, OneOf(:name, "child"))
                children = [child]
                items = Base.typename(m.Collection).wrapper(children, nothing)
                @test typeof(items).parameters[1] === typeof(child)
                @test items.children === children
            end
        end
    end
end
end # module
