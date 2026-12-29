module Codecs

using BufferedStreams: BufferedOutputStream, BufferedInputStream

@enum(WireType::UInt32, VARINT=0, FIXED64=1, LENGTH_DELIMITED=2, START_GROUP=3, END_GROUP=4, FIXED32=5)

abstract type AbstractProtoDecoder end
abstract type AbstractProtoEncoder end
get_stream(d::AbstractProtoDecoder) = d.io

mutable struct ProtoDecoder{I<:IO,F<:Function} <: AbstractProtoDecoder
    const io::I
    const message_done::F
end
ProtoDecoder(io::IO) = ProtoDecoder(io, eof)

# The generated decoder passes a byte offset for a length-delimited message and
# the opening field number for a group. Older callers pass 0 for all groups.
function message_done(d::AbstractProtoDecoder, limit::Int, group::Bool)
    io = get_stream(d)
    group && return _consume_end_group(io, limit)
    return d.message_done(io) || (limit > 0 && position(io) >= limit)
end

function _consume_end_group(io::IO, expected::Integer)
    # The first byte tells us the wire type, but not necessarily the field number.
    first_byte = peek(io)
    first_byte & 0x07 == UInt8(END_GROUP) || return false
    field = vbyte_decode(io, UInt64) >> 3
    # Earlier ProtoBuf.jl writers closed every group with a bare 0x04.
    if field != expected && expected != 0 && first_byte != UInt8(END_GROUP)
        error("Expected END_GROUP for field $expected, got field $field")
    end
    return true
end

struct ProtoEncoder{I<:IO} <: AbstractProtoEncoder
    io::I
end

zigzag_encode(x::T) where {T <: Integer} = xor(x << 1, x >> (8 * sizeof(T) - 1))
zigzag_decode(x::T) where {T <: Integer} = xor(x >> 1, -(x & T(1)))

mutable struct BufferedVector{T}
    elements::Vector{T}
    occupied::Int
end
BufferedVector{T}() where {T} = BufferedVector(T[], 0)
BufferedVector(v::Vector{T}) where {T} = BufferedVector{T}(v, length(v))
Base.getindex(x::BufferedVector) = resize!(x.elements, x.occupied)
empty!(buffer::BufferedVector) = buffer.occupied = 0
@inline function Base.setindex!(buffer::BufferedVector{T}, x::T) where {T}
    if length(buffer.elements) == buffer.occupied
        Base._growend!(buffer.elements, _grow_by(T))
    end
    buffer.occupied += 1
    @inbounds buffer.elements[buffer.occupied] = x
end
_grow_by(::Type{T}) where {T<:Union{UInt32,UInt64,Int64,Int32,Enum{Int32},Enum{UInt32}}} = div(128, sizeof(T))
_grow_by(::Type) = 16
_grow_by(::Type{T}) where {T<:Union{Bool,UInt8}} = 64

include("encoded_size.jl")
include("vbyte.jl")
include("decode.jl")
include("encode.jl")

export encode, decode


# Backwards compatibility with older decode methods

message_done(d::ProtoDecoder) = d.message_done(d.io)
struct LengthDelimitedProtoDecoder{I<:IO} <: AbstractProtoDecoder
    io::I
    endpos::Int
end
message_done(d::LengthDelimitedProtoDecoder) = d.endpos == position(d.io)

struct GroupProtoDecoder{I<:IO} <: AbstractProtoDecoder
    io::I
    field_number::Int
end
message_done(d::GroupProtoDecoder) = _consume_end_group(d.io, d.field_number)

end # module
