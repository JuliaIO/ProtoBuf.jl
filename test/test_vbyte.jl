using ProtoBuf: Codecs
using .Codecs: vbyte_decode, vbyte_encode
using Test

test_vbyte_decode(bytes, expected) = @test vbyte_decode(PipeBuffer(bytes), typeof(unsigned(expected))) == unsigned(expected)
test_vbyte_encode(input, expected) = (io = IOBuffer(); vbyte_encode(io, unsigned(input)); @test take!(io) == expected)
test_vbyte_roundtrip(input) = (io = PipeBuffer(); vbyte_encode(io, unsigned(input)); @test vbyte_decode(io, typeof(unsigned(input))) == input)

@testset "vbyte" begin
    @testset "decode" begin
        @testset "UInt32" begin
            test_vbyte_decode(UInt8[0x00], UInt32(0))
            test_vbyte_decode(UInt8[0x01], UInt32(1))
            test_vbyte_decode(UInt8[0x80, 0x01], UInt32(128))
            test_vbyte_decode(UInt8[0x80, 0x80, 0x01], UInt32(1) << 14)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x01], UInt32(1) << 21)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x01], UInt32(1) << 28)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x08], UInt32(1) << 31)

            # For robustness, UInt32 should be able to decode UInt64 varints
            # truncating to UInt32
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x88, 0x00], UInt32(1) << 31)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x88, 0x80, 0x00], UInt32(1) << 31)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x88, 0x80, 0x80, 0x00], UInt32(1) << 31)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x88, 0x80, 0x80, 0x80, 0x00], UInt32(1) << 31)
            test_vbyte_decode(UInt8[0xaa, 0xaa, 0xaa, 0xaa, 0x2a, 0xaa, 0xaa, 0xaa, 0x2a], 0xa54a952a)

            # Negative int32 and enum values take 10 bytes; all of them must be consumed
            io = PipeBuffer(UInt8[0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x2a])
            @test vbyte_decode(io, UInt32) == 0xfffffffe
            @test read(io, UInt8) == 0x2a

            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x05], mapreduce(i->UInt64(i) << 7(i - 1), |, 5:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x04], mapreduce(i->UInt64(i) << 7(i - 1), |, 4:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x03], mapreduce(i->UInt64(i) << 7(i - 1), |, 3:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x02], mapreduce(i->UInt64(i) << 7(i - 1), |, 2:-1:0))
            test_vbyte_decode(UInt8[0x01], mapreduce(i->UInt64(i) << 7(i - 1), |, 1:-1:0))
        end
        @testset "UInt64" begin
            test_vbyte_decode(UInt8[0x00], UInt64(0))
            test_vbyte_decode(UInt8[0x01], UInt64(1))
            test_vbyte_decode(UInt8[0x80, 0x01], UInt64(128))
            test_vbyte_decode(UInt8[0x80, 0x80, 0x01], UInt64(1) << 14)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x01], UInt64(1) << 21)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x01], UInt64(1) << 28)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x01], UInt64(1) << 35)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01], UInt64(1) << 42)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01], UInt64(1) << 49)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01], UInt64(1) << 56)
            test_vbyte_decode(UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01], UInt64(1) << 63)
            test_vbyte_decode(UInt8[0xaa, 0xaa, 0xaa, 0xaa, 0xaa, 0xaa, 0xaa, 0xaa, 0xaa, 0x2a], 0x2a54a952a54a952a)

            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x70], mapreduce(i->UInt64(i) << 7(i - 1), |, 10:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x0a], mapreduce(i->UInt64(i) << 7(i - 1), |, 9:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x09], mapreduce(i->UInt64(i) << 7(i - 1), |, 9:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x08], mapreduce(i->UInt64(i) << 7(i - 1), |, 8:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x07], mapreduce(i->UInt64(i) << 7(i - 1), |, 7:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x06], mapreduce(i->UInt64(i) << 7(i - 1), |, 6:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x84, 0x05], mapreduce(i->UInt64(i) << 7(i - 1), |, 5:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x83, 0x04], mapreduce(i->UInt64(i) << 7(i - 1), |, 4:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x82, 0x03], mapreduce(i->UInt64(i) << 7(i - 1), |, 3:-1:0))
            test_vbyte_decode(UInt8[0x81, 0x02], mapreduce(i->UInt64(i) << 7(i - 1), |, 2:-1:0))
            test_vbyte_decode(UInt8[0x01], mapreduce(i->UInt64(i) << 7(i - 1), |, 1:-1:0))
        end
    end

    @testset "decode more than 10 bytes" begin
        @test_throws ErrorException vbyte_decode(PipeBuffer(UInt8[fill(0x80, 10); 0x00]), UInt32)
        @test_throws ErrorException vbyte_decode(PipeBuffer(UInt8[fill(0x80, 10); 0x00]), Int32)
        @test_throws ErrorException vbyte_decode(PipeBuffer(UInt8[fill(0x80, 10); 0x00]), UInt64)
        @test_throws ErrorException vbyte_decode(PipeBuffer(UInt8[fill(0x80, 10); 0x00]), Int64)
    end

    @testset "decode signed types" begin
        @test vbyte_decode(PipeBuffer(UInt8[0x00]), Int32) === Int32(0)
        @test vbyte_decode(PipeBuffer(UInt8[0x7f]), Int32) === Int32(127)
        @test vbyte_decode(PipeBuffer(UInt8[0x80, 0x01]), Int32) === Int32(128)
        @test vbyte_decode(PipeBuffer(UInt8[0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01]), Int32) === Int32(-2)
        @test vbyte_decode(PipeBuffer(UInt8[0x00]), Int64) === Int64(0)
        @test vbyte_decode(PipeBuffer(UInt8[0x7f]), Int64) === Int64(127)
        @test vbyte_decode(PipeBuffer(UInt8[0x80, 0x01]), Int64) === Int64(128)
        @test vbyte_decode(PipeBuffer(UInt8[0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01]), Int64) === Int64(-2)
    end

    @testset "multi-byte decode stays outlined" begin
        # Avoid inlining the multi-byte continuation stages into generated message decoders
        # with hundreds of varint/bool fields.
        function calls_vbyte_slow(f, argtypes)
            ci, _ = only(Base.code_typed(f, argtypes))
            return any(ci.code) do stmt
                stmt isa Expr && stmt.head === :invoke || return false
                target = stmt.args[1]
                mi = target isa Core.MethodInstance ? target : target.def
                return mi.def.name === :_vbyte_decode_slow
            end
        end
        for T in (UInt32, Int32, UInt64, Int64)
            @test calls_vbyte_slow(vbyte_decode, (IOBuffer, Type{T}))
        end
        @test calls_vbyte_slow(Codecs.decode, (Codecs.ProtoDecoder{IOBuffer,typeof(eof)}, Type{Bool}))
    end

    @testset "encode" begin
        @testset "UInt32" begin
            test_vbyte_encode(UInt32(0), UInt8[0x00])
            test_vbyte_encode(UInt32(1), UInt8[0x01])
            test_vbyte_encode(UInt32(128), UInt8[0x80, 0x01])
            test_vbyte_encode(UInt32(1) << 14, UInt8[0x80, 0x80, 0x01])
            test_vbyte_encode(UInt32(1) << 21, UInt8[0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt32(1) << 28, UInt8[0x80, 0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt32(1) << 31, UInt8[0x80, 0x80, 0x80, 0x80, 0x08])

            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 5:-1:0), UInt8[0x81, 0x82, 0x83, 0x84, 0x05])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 4:-1:0), UInt8[0x81, 0x82, 0x83, 0x04])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 3:-1:0), UInt8[0x81, 0x82, 0x03])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 2:-1:0), UInt8[0x81, 0x02])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 1:-1:0), UInt8[0x01])
        end
        @testset "UInt64" begin
            test_vbyte_encode(UInt64(0), UInt8[0x00])
            test_vbyte_encode(UInt64(1), UInt8[0x01])
            test_vbyte_encode(UInt64(128), UInt8[0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 14, UInt8[0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 21, UInt8[0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 28, UInt8[0x80, 0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 35, UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 42, UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 49, UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 56, UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01])
            test_vbyte_encode(UInt64(1) << 63, UInt8[0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01])

            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 10:-1:0), UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x09])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 9:-1:0),  UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x09])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 8:-1:0),  UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x08])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 7:-1:0),  UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x07])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 6:-1:0),  UInt8[0x81, 0x82, 0x83, 0x84, 0x85, 0x06])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 5:-1:0),  UInt8[0x81, 0x82, 0x83, 0x84, 0x05])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 4:-1:0),  UInt8[0x81, 0x82, 0x83, 0x04])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 3:-1:0),  UInt8[0x81, 0x82, 0x03])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 2:-1:0),  UInt8[0x81, 0x02])
            test_vbyte_encode(mapreduce(i->UInt64(i) << 7(i - 1), |, 1:-1:0),  UInt8[0x01])
        end
    end

    @testset "idempotency" begin
        @testset "UInt32" begin
            for b in Iterators.product(((0x00, 0xFF) for _ in 1:4)...)
                test_vbyte_roundtrip(reinterpret(UInt32, collect(b))[1])
            end
            for b in Iterators.product(((0x00, 0x01) for _ in 1:4)...)
                test_vbyte_roundtrip(reinterpret(UInt32, collect(b))[1])
            end
            for b in Iterators.product(((0x00, 0x80) for _ in 1:4)...)
                test_vbyte_roundtrip(reinterpret(UInt32, collect(b))[1])
            end
            for b in Iterators.product(((0x00, 0xaa) for _ in 1:4)...)
                test_vbyte_roundtrip(reinterpret(UInt32, collect(b))[1])
            end
        end

        @testset "UInt64" begin
            for b in Iterators.product(((0x00, 0xFF) for _ in 1:8)...)
                test_vbyte_roundtrip(reinterpret(UInt64, collect(b))[1])
            end
            for b in Iterators.product(((0x00, 0x01) for _ in 1:8)...)
                test_vbyte_roundtrip(reinterpret(UInt64, collect(b))[1])
            end
            for b in Iterators.product(((0x00, 0x80) for _ in 1:8)...)
                test_vbyte_roundtrip(reinterpret(UInt64, collect(b))[1])
            end
            for b in Iterators.product(((0x00, 0xaa) for _ in 1:8)...)
                test_vbyte_roundtrip(reinterpret(UInt64, collect(b))[1])
            end
        end
    end
end