function decode_tag(d::AbstractProtoDecoder)
    b = vbyte_decode(get_stream(d), UInt32)
    field_number = b >> 3
    wire_type = WireType(b & 0x07)
    wire_type == END_GROUP && error("Unexpected END_GROUP for field $field_number")
    return field_number, wire_type
end

const _ScalarTypes = Union{Float64,Float32,Int32,Int64,UInt64,UInt32,Bool,String,Vector{UInt8}}
const _ScalarTypesEnum = Union{_ScalarTypes,Enum}

# uint32, uint64
decode(d::AbstractProtoDecoder, ::Type{T}) where {T <: Union{UInt32,UInt64}} = vbyte_decode(get_stream(d), T)
# int32: Negative int32 are encoded in 10 bytes...
# TODO: add check the int is negative if larger than typemax UInt32
decode(d::AbstractProtoDecoder, ::Type{Int32}) = reinterpret(Int32, UInt32(vbyte_decode(get_stream(d), UInt64) % UInt32))
# int64
decode(d::AbstractProtoDecoder, ::Type{Int64}) = reinterpret(Int64, vbyte_decode(get_stream(d), UInt64))
# sfixed32, sfixed64, # fixed32, fixed64
decode(d::AbstractProtoDecoder, ::Type{T}, ::Type{Val{:fixed}}) where {T <: Union{Int32,Int64,UInt32,UInt64}} = read(get_stream(d), T)
# sint32, sint64
function decode(d::AbstractProtoDecoder, ::Type{T}, ::Type{Val{:zigzag}}) where {T <: Union{Int32,Int64}}
    v = vbyte_decode(get_stream(d), unsigned(T))
    z = zigzag_decode(v)
    return reinterpret(T, z)
end
# bool is a varint on the wire; like Google's parsers, read any nonzero value as true.
decode(d::AbstractProtoDecoder, ::Type{Bool}) = vbyte_decode(get_stream(d), UInt64) != 0
function decode(d::AbstractProtoDecoder, ::Type{T}) where {T <: Union{Enum{Int32},Enum{UInt32}}}
    val = vbyte_decode(get_stream(d), UInt32)
    return Core.bitcast(T, reinterpret(Int32, val))
end
decode(d::AbstractProtoDecoder, ::Type{T}) where {T <: Union{Float64,Float32}} = read(get_stream(d), T)
# A map entry is a message with the key in field 1 and the value in field 2. Either can be
# missing (it then takes its default value), they can come in any order, and unknown fields
# are skipped. `KE` and `VE` are `Nothing` or the `Val{:fixed}`/`Val{:zigzag}` encoding.
function _decode_map_entry!(d::AbstractProtoDecoder, buffer::Dict{K,V}, ::Type{KE}, ::Type{VE}) where {K,V,KE,VE}
    io = get_stream(d)
    pair_end_pos = vbyte_decode(io, UInt32) + position(io)
    key = _map_default(K)
    val = nothing
    while position(io) < pair_end_pos
        field_number, wire_type = decode_tag(d)
        if field_number == 1 && wire_type != START_GROUP
            key = _decode_map_part(d, K, KE)
        elseif field_number == 2 && wire_type != START_GROUP
            v = _decode_map_part(d, V, VE)
            # The value usually comes last. Storing it here keeps it out of the
            # Union{Nothing,V} variable, which would allocate for message values.
            if position(io) == pair_end_pos
                buffer[key] = v
                return nothing
            end
            val = v
        else
            skip(d, wire_type, field_number)
        end
    end
    @assert position(io) == pair_end_pos
    buffer[key] = isnothing(val) ? _map_default(V) : val
    return nothing
end
_decode_map_part(d, ::Type{T}, ::Type{Nothing}) where {T<:_ScalarTypesEnum} = decode(d, T)
_decode_map_part(d, ::Type{T}, ::Type{Nothing}) where {T} = decode(d, Ref{T})
_decode_map_part(d, ::Type{T}, ::Type{E}) where {T,E<:Val} = decode(d, T, E)

_map_default(::Type{T}) where {T<:Number} = zero(T)
_map_default(::Type{String}) = ""
_map_default(::Type{Vector{UInt8}}) = UInt8[]
_map_default(::Type{T}) where {T<:Enum} = Core.bitcast(T, Int32(0))
_map_default(::Type{T}) where {T} = decode(ProtoDecoder(IOBuffer()), T)

_map_encoding(K) = K === Nothing ? Nothing : Val{K}

decode!(d::AbstractProtoDecoder, buffer::Dict) = _decode_map_entry!(d, buffer, Nothing, Nothing)
function decode!(d::AbstractProtoDecoder, buffer::Dict, ::Type{Val{Tuple{K,V}}}) where {K,V}
    return _decode_map_entry!(d, buffer, _map_encoding(K), _map_encoding(V))
end

function decode(d::AbstractProtoDecoder, ::Type{String})
    bytelen = vbyte_decode(get_stream(d), UInt32)
    str = Base._string_n(bytelen)
    Base.unsafe_read(get_stream(d), pointer(str), bytelen)
    return str
end
function decode!(d::AbstractProtoDecoder, buffer::BufferedVector{String})
    buffer[] = decode(d, String)
    return nothing
end

function decode(d::AbstractProtoDecoder, ::Type{Vector{UInt8}})
    bytelen = vbyte_decode(get_stream(d), UInt32)
    return _read_bytes(get_stream(d), bytelen)
end
function decode(d::AbstractProtoDecoder, ::Type{Base.CodeUnits{UInt8, String}})
    bytelen = vbyte_decode(get_stream(d), UInt32)
    return _read_bytes(get_stream(d), bytelen)
end
# `read(io, n)` returns fewer bytes at the end of the input instead of throwing.
function _read_bytes(io::IO, n::Integer)
    bytes = read(io, n)
    length(bytes) == n || throw(EOFError())
    return bytes
end
function decode!(d::AbstractProtoDecoder, buffer::BufferedVector{Vector{UInt8}})
    buffer[] = decode(d, Vector{UInt8})
    return nothing
end

function decode!(d::AbstractProtoDecoder, w::WireType, buffer::BufferedVector{T}) where {T <: Union{Int32,Int64,UInt32,UInt64,Enum{Int32},Enum{UInt32}}}
    if w == LENGTH_DELIMITED
        io = get_stream(d)
        bytelen = vbyte_decode(io, UInt32)
        endpos = bytelen + position(io)
        while position(io) < endpos
            buffer[] = decode(d, T)
        end
        @assert position(io) == endpos
    else
        buffer[] = decode(d, T)
    end
    return nothing
end

# Packed bools are usually one byte each, so size the buffer for that, then read varints.
function decode!(d::AbstractProtoDecoder, w::WireType, buffer::BufferedVector{Bool})
    w == LENGTH_DELIMITED || (buffer[] = decode(d, Bool); return nothing)
    io = get_stream(d)
    bytelen = vbyte_decode(io, UInt32)
    endpos = bytelen + position(io)
    n = buffer.occupied
    resize!(buffer.elements, n + bytelen)
    while position(io) < endpos
        n += 1
        @inbounds buffer.elements[n] = decode(d, Bool)
    end
    buffer.occupied = n
    @assert position(io) == endpos
    return nothing
end

function decode!(d::AbstractProtoDecoder, w::WireType, buffer::BufferedVector{T}, ::Type{Val{:zigzag}}) where {T <: Union{Int32,Int64}}
    if w == LENGTH_DELIMITED
        io = get_stream(d)
        bytelen = vbyte_decode(io, UInt32)
        endpos = bytelen + position(io)
        while position(io) < endpos
            buffer[] = decode(d, T, Val{:zigzag})
        end
        @assert position(io) == endpos
    else
        buffer[] = decode(d, T, Val{:zigzag})
    end
    return nothing
end

function decode!(d::AbstractProtoDecoder, w::WireType, buffer::BufferedVector{T}, ::Type{Val{:fixed}}) where {T <: Union{Int32,Int64,UInt32,UInt64}}
    if w == LENGTH_DELIMITED
        io = get_stream(d)
        bytelen = vbyte_decode(io, UInt32)
        n_incoming = div(bytelen, sizeof(T))
        n_current = length(buffer.elements)
        resize!(buffer.elements, n_current + n_incoming)
        endpos = bytelen + position(io)
        for i in (n_current+1):(n_current + n_incoming)
            buffer.occupied += 1
            @inbounds buffer.elements[i] = decode(d, T, Val{:fixed})
        end
        @assert position(io) == endpos
    else
        buffer[] = decode(d, T, Val{:fixed})
    end
    return nothing
end

function decode!(d::AbstractProtoDecoder, w::WireType, buffer::BufferedVector{T}) where {T <: Union{Float32,Float64}}
    if w == LENGTH_DELIMITED
        io = get_stream(d)
        bytelen = vbyte_decode(io, UInt32)
        n_incoming = div(bytelen, sizeof(T))
        n_current = length(buffer.elements)
        resize!(buffer.elements, n_current + n_incoming)
        endpos = bytelen + position(io)
        for i in (n_current+1):(n_current + n_incoming)
            buffer.occupied += 1
            @inbounds buffer.elements[i] = decode(d, T)
        end
        @assert position(io) == endpos
    else
        buffer[] = decode(d, T)
    end
    return nothing
end

@noinline function _warn_old_decode_method()
    @warn "You are using code generated by an older version of ProtoBuf.jl, which \
    was deprecated. Please regenerate your protobuf definitions with the current version of \
    ProtoBuf.jl. The new version will allow for defining custom AbstractProtoDecoder variants. \
    This warning is only printed once per session." maxlog=1
    return nothing
end

@noinline function _decode_pos_error(@nospecialize(T), endpos, pos)
    throw(AssertionError(lazy"$(T) decode: expected position $(endpos), got $(pos)"))
end

# This method handles messages decoded as OneOf / repeated. We expect `decode(d, T)`
# to be generated / provided by the user. We do this so that we can conditionally
# eat the length varint (which is not present when decoding a toplevel message).
# We don't reuse the decode!(d::AbstractProtoDecoder, buffer::Base.RefValue{T}) method above
# as with OneOf fields, we can't be sure that the previous OneOf value was also T.
function decode(d::AbstractProtoDecoder, ::Type{Ref{T}}) where {T}
    io = get_stream(d)
    bytelen = vbyte_decode(io, UInt32)
    endpos = bytelen + position(io)
    if hasmethod(decode, Tuple{AbstractProtoDecoder, Type{T}, Int, Bool})
        out = decode(d, T, endpos, false)
    else
        _warn_old_decode_method()
        out = decode(LengthDelimitedProtoDecoder(get_stream(d), endpos), T)
    end
    pos = position(io)
    pos == endpos || _decode_pos_error(T, endpos, pos)
    return out
end

function decode!(d::AbstractProtoDecoder, buffer::BufferedVector{T}) where {T}
    buffer[] = decode(d, Ref{T})
    return nothing
end

function decode(d::AbstractProtoDecoder, ::Type{Ref{T}}, ::Type{Val{:group}}, field_number::Int=0) where {T}
    if hasmethod(decode, Tuple{AbstractProtoDecoder, Type{T}, Int, Bool})
        out = decode(d, T, field_number, true)
    else
        _warn_old_decode_method()
        out = decode(GroupProtoDecoder(get_stream(d), field_number), T)
    end
    return out
end

function decode!(d::AbstractProtoDecoder, buffer::BufferedVector{T}, ::Type{Val{:group}}, field_number::Int=0) where {T}
    buffer[] = decode(d, Ref{T}, Val{:group}, field_number)
    return nothing
end

# When the type signature on buffer was Base.RefValue{Union{T,Nothing}} where T,
# Aqua was complaining about an unbound type parameter.
function decode!(d::AbstractProtoDecoder, buffer::Base.RefValue{S}) where {S>:Nothing}
    T = Core.Compiler.typesubtract(S, Nothing, 2)
    if !isnothing(buffer[])
        buffer[] = _merge_structs(getindex(buffer)::T, decode(d, Ref{T}))
    else
        buffer[] = decode(d, Ref{T})
    end
    return nothing
end

# Code generated by ProtoBuf.jl 1.3.0 and earlier decodes required message fields into a
# `Ref{T}()`. When `T` is stored inline without pointers, `isassigned` is true even for a
# fresh `Ref{T}()`, so such a buffer counts as unwritten.
_was_written(buffer::Base.RefValue{T}) where {T} = isassigned(buffer) && !isassigned(Ref{T}())

function decode!(d::AbstractProtoDecoder, buffer::Base.RefValue{T}) where {T}
    if _was_written(buffer)
        buffer[] = _merge_structs(buffer[], decode(d, Ref{T}))
    else
        buffer[] = decode(d, Ref{T})
    end
    return nothing
end

function decode!(d::AbstractProtoDecoder, buffer::Base.RefValue{S}, ::Type{Val{:group}}, field_number::Int=0) where {S>:Nothing}
    T = Core.Compiler.typesubtract(S, Nothing, 2)
    if !isnothing(buffer[])
        buffer[] = _merge_structs(getindex(buffer)::T, decode(d, Ref{T}, Val{:group}, field_number))
    else
        buffer[] = decode(d, Ref{T}, Val{:group}, field_number)
    end
    return nothing
end

function decode!(d::AbstractProtoDecoder, buffer::Base.RefValue{T}, ::Type{Val{:group}}, field_number::Int=0) where {T}
    if _was_written(buffer)
        buffer[] = _merge_structs(buffer[], decode(d, Ref{T}, Val{:group}, field_number))
    else
        buffer[] = decode(d, Ref{T}, Val{:group}, field_number)
    end
    return nothing
end

required_field(value, name::String) = isnothing(value) ? _missing_required_field(name) : value
@noinline _missing_required_field(name::String) = error("Required field `$(name)` is missing from the encoded message")

# From docs: Normally, an encoded message would never have more than one instance of a non-repeated field.
# ...
# For embedded message fields, the parser merges multiple instances of the same field, as if with the
# Message::MergeFrom method – that is, all singular scalar fields in the latter instance replace
# those in the former, singular embedded messages are merged, and repeated fields are concatenated.
# The effect of these rules is that parsing the concatenation of two encoded messages
# produces exactly the same result as if you had parsed the two messages separately
# and merged the resulting objects
@generated function _merge_structs(s1::Union{Nothing,T}, s2::T) where {T}
    isbitstype(s1) && return :(return s2)
    # TODO: Error gracefully on unsuported types like Missing, Matrices...
    #       Would be easier if we have a HolyTrait for user defined structs
    merged_values = Tuple(
        (
            type <: _ScalarTypesEnum ? :(s2.$(name)) :
            type <: AbstractVector ? :(vcat(s1.$(name), s2.$(name))) :
            :(_merge_structs(s1.$(name), s2.$(name)))
        )
        for (name, type)
        in zip(fieldnames(T), fieldtypes(T))
    )
    return quote T($(merged_values...)) end
end

# A later instance that leaves an optional message field unset keeps the earlier value.
_merge_structs(s1, ::Nothing) = s1
_merge_structs(::Nothing, ::Nothing) = nothing

@generated function _merge_structs!(s1::Union{Nothing,T}, s2::T) where {T}
    isbitstype(s1) && :(return nothing)
    exprs = Expr[]
    for (name, type) in zip(fieldnames(T), fieldtypes(T))
        (type <: _ScalarTypesEnum) && continue
        if (type <: AbstractVector)
            push!(exprs, :(prepend!(s2.$(name), s1.$(name));))
        else
            push!(exprs, :(_merge_structs!(s1.$(name), s2.$(name));))
        end
    end
    return quote
        $(exprs...)
        return nothing
    end
end

# `skip` stops silently at the end of an IOBuffer or IOStream. Reading the last byte
# makes a truncated input throw EOFError.
function _skip_bytes(io::IO, n::Integer)
    n > 0 || return nothing
    skip(io, n - 1)
    read(io, UInt8)
    return nothing
end

@inline function Base.skip(d::AbstractProtoDecoder, wire_type::WireType, field_number::Integer=0)
    io = get_stream(d)
    if wire_type == VARINT
        vbyte_decode(io, UInt64)
    elseif wire_type == FIXED64
        _skip_bytes(io, 8)
    elseif wire_type == LENGTH_DELIMITED
        bytelen = vbyte_decode(io, UInt32)
        _skip_bytes(io, bytelen)
    elseif wire_type == START_GROUP
        while !_consume_end_group(io, field_number)
            number, wire = decode_tag(d)
            skip(d, wire, number)
        end
    elseif wire_type == FIXED32
        _skip_bytes(io, 4)
    else
        error("Encountered END_GROUP wiretype while skipping")
    end
    return nothing
end
