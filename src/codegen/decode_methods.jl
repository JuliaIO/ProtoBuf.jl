_decoding_val_type(t::AbstractProtoType) = ""
_decoding_val_type(t::AbstractProtoFixedType) = ":fixed"
_decoding_val_type(t::T) where {T<:Union{SInt32Type,SInt64Type}} = ":zigzag"

function _decode_scalar(f::FieldType, ctx::Context)
    tag = _decoding_val_type(f.type)
    arg = isempty(tag) ? "" : ", Val{$tag}"
    return "PB.decode(d, $(jl_typename(f.type, ctx))$arg)"
end

jl_type_decode_expr(f::FieldType, ctx::Context) = "$(jl_decode_local(f)) = $(_decode_scalar(f, ctx))"
function jl_type_decode_expr(f::FieldType{MapType}, ::Context)
    K = _decoding_val_type(f.type.keytype)
    V = _decoding_val_type(f.type.valuetype)
    isempty(V) && isempty(K)  && return "PB.decode!(d, $(jl_decode_local(f)))"
    !isempty(V) && isempty(K) && return "PB.decode!(d, $(jl_decode_local(f)), Val{Tuple{Nothing,$(V)}})"
    isempty(V) && !isempty(K) && return "PB.decode!(d, $(jl_decode_local(f)), Val{Tuple{$(K),Nothing}})"
    return "PB.decode!(d, $(jl_decode_local(f)), Val{Tuple{$(K),$(V)}})"
end

function jl_type_decode_repeated_expr(f::FieldType{T}, ::Context) where {T<:Union{StringType,BytesType}}
    return "PB.decode!(d, $(jl_decode_local(f)))"
end
function jl_type_decode_repeated_expr(f::FieldType{T}, ::Context) where {T<:AbstractProtoNumericType}
    return "PB.decode!(d, wire_type, $(jl_decode_local(f)))"
end
function jl_type_decode_repeated_expr(f::FieldType{T}, ::Context) where {T<:AbstractProtoFixedType}
    return "PB.decode!(d, wire_type, $(jl_decode_local(f)), Val{:fixed})"
end
function jl_type_decode_repeated_expr(f::FieldType{T}, ::Context) where {T<:Union{SInt32Type,SInt64Type}}
    return "PB.decode!(d, wire_type, $(jl_decode_local(f)), Val{:zigzag})"
end
function jl_type_decode_repeated_expr(f::FieldType{ReferencedType}, ctx::Context)
    _is_message(f.type, ctx) && return "PB.decode!(d, $(jl_decode_local(f)))"
    return "PB.decode!(d, wire_type, $(jl_decode_local(f)))"
end
function jl_type_decode_expr(f::FieldType{ReferencedType}, ctx::Context)
    _is_message(f.type, ctx) && return "PB.decode!(d, $(jl_decode_local(f)))"
    return "$(jl_decode_local(f)) = PB.decode(d, $(jl_typename(f.type, ctx)))"
end

function print_field_condition(io, f, i)
    # A group and a non-group with the same field number are unknown to each other.
    op = f isa GroupType ? "==" : "!="
    println(io, "    " ^ 2, i == 1 ? "if " : "elseif ", "field_number == $(f.number) && wire_type $op PB.Codecs.START_GROUP")
end

function field_decode_expr(io, f::FieldType, i, ctx::Context)
    if _is_repeated_field(f)
        decode_expr = jl_type_decode_repeated_expr(f, ctx)
    else
        decode_expr = jl_type_decode_expr(f, ctx)
    end
    print_field_condition(io, f, i)
    println(io, "    " ^ 3, decode_expr)
    return nothing
end

jl_type_oneof_decode_expr(f::FieldType, ctx::Context) = "OneOf(:$(jl_fieldname(f)), $(_decode_scalar(f, ctx)))"
jl_type_oneof_decode_expr(f::GroupType, ctx::Context) = "OneOf(:$(jl_fieldname(f)), PB.decode(d, Ref{$(jl_typename(f.type, ctx))}, Val{:group}, $(f.number)))"
function jl_type_oneof_decode_expr(f::FieldType{ReferencedType}, ctx::Context)
      _is_message(f.type, ctx) && return "OneOf(:$(jl_fieldname(f)), PB.decode(d, Ref{$(jl_typename(f.type, ctx))}))"
      return "OneOf(:$(jl_fieldname(f)), PB.decode(d, $(jl_typename(f.type, ctx))))"
end
function field_decode_expr(io, field::OneOfType, i, ctx::Context)
    field_name = jl_decode_local(field)
    for (j, case) in enumerate(field.fields)
        print_field_condition(io, case, i + j - 1)
        println(io, "    " ^ 3, field_name, " = ", jl_type_oneof_decode_expr(case, ctx))
    end
    return nothing
end

function field_decode_expr(io, field::GroupType, i, ::Context)
    field_name = jl_decode_local(field)
    print_field_condition(io, field, i)
    println(io, "    " ^ 3, "PB.decode!(d, ", field_name, ", Val{:group}, $(field.number))")
    return nothing
end

jl_fieldname_deref(f, ::Context) = _is_repeated_field(f) ? "$(jl_decode_local(f))[]" : jl_decode_local(f)
function jl_fieldname_deref(f::FieldType{ReferencedType}, ctx::Context)
    _is_message(f.type, ctx) && return _message_deref(f, ctx)
    return _is_repeated_field(f) ? "$(jl_decode_local(f))[]" : jl_decode_local(f)
end
jl_fieldname_deref(f::GroupType, ctx::Context) = _message_deref(f, ctx)

function _message_deref(f::Union{FieldType{ReferencedType},GroupType}, ctx::Context)
    deref = "$(jl_decode_local(f))[]"
    (_is_repeated_field(f) || _is_optional_referenced_message(f, ctx)) && return deref
    field = string(ctx._toplevel_raw_name[], '.', f isa GroupType ? f.field_name : f.name)
    return "PB.required_field($(deref), $(repr(field)))"
end


function generate_decode_method(io, t::MessageType, ctx::Context)
    println(io, "function PB.decode(d::PB.AbstractProtoDecoder, ::Type{<:$(safename(t))}, _endpos::$BASE_MODULE.Int=0, _group::$BASE_MODULE.Bool=false)")
    n = length(t.fields)
    has_fields = n > 0
    for field in t.fields
        println(io, "    ", jl_decode_local(field)::String, " = ", jl_init_value(field, ctx)::String)
    end
    println(io, "    while !PB.message_done(d, _endpos, _group)")
    println(io, "        field_number, wire_type = PB.decode_tag(d)")
    for (i, field) in enumerate(t.fields)
        field_decode_expr(io, field, i, ctx)
    end
    has_fields && println(io, "        else")
    println(io, "    " ^ (3 - !has_fields), "$BASE_MODULE.skip(d, wire_type, field_number)")
    has_fields && println(io, "        end")
    println(io, "    end")
    print(io, "    return ")
    _maybe_parametrize_constructor_to_handle_oneofs(io, t, ctx, _decode_local)
    print(io, "(")
    for (i, field) in enumerate(t.fields)
        print(io, jl_fieldname_deref(field, ctx))
        i < n && (print(io, ", "))
    end
    println(io, ")")
    println(io, "end")
end
