function encode_condition(f::Union{FieldType,GroupType}, ctx::Context)
    if _is_repeated_field(f)
        return "!isempty(x.$(jl_fieldname(f)))"
    else
        return _encode_condition(f, ctx)
    end
end
_encode_condition(@nospecialize(f::FieldType), ctx::Context) = "x.$(jl_fieldname(f)) != $(jl_init_value(f, ctx))"
_encode_condition(f::FieldType{<:AbstractProtoFloatType}, ctx:: Context) = "x.$(jl_fieldname(f)) !== $(jl_init_value(f, ctx))"
_encode_condition(f::FieldType{<:MapType}, ::Context) = "!isempty(x.$(jl_fieldname(f)))"
function _encode_condition(f::FieldType{T}, ctx::Context) where {T<:Union{StringType,BytesType}}
    default = get(f.options, "default", nothing)
    if default === nothing
        return "!isempty(x.$(jl_fieldname(f)))"
    end
    return "x.$(jl_fieldname(f)) != $(jl_init_value(f, ctx))"
end
_encode_condition(f::GroupType, ::Context) = "!isnothing(x.$(jl_fieldname(f)))"
function _encode_condition(f::FieldType{ReferencedType}, ctx::Context)
    if _is_message(f.type, ctx)
        return "!isnothing(x.$(jl_fieldname(f)))"
    else
        return "x.$(jl_fieldname(f)) != $(jl_init_value(f, ctx))"
    end
end

# Encoding and size calculation must use the same wire representation, including
# for repeated fields and members of a oneof.
_encoding_arg(::GroupType) = ", Val{:group}"
function _encoding_arg(f::FieldType)
    tag = _decoding_val_type(f.type)
    return isempty(tag) ? "" : ", Val{$tag}"
end
function _encoding_arg(f::FieldType{MapType})
    K = _decoding_val_type(f.type.keytype)
    V = _decoding_val_type(f.type.valuetype)
    isempty(K) && isempty(V) && return ""
    isempty(K) && (K = "Nothing")
    isempty(V) && (V = "Nothing")
    return ", Val{Tuple{$K,$V}}"
end

function print_field_encode_expr(io, f::Union{FieldType,GroupType}, ctx::Context)
    print(io, "    ")
    _needs_encoding_condition(f, ctx) && print(io, encode_condition(f, ctx), " && ")
    println(io, "PB.encode(e, $(f.number), x.$(jl_fieldname(f))$(_encoding_arg(f)))")
end

# OneOf fields are typed as e.g. `Union{Nothing,OneOf{<:Union{Int32,String}}}`, which is not
# concrete. Each read of `x.<oneof>` followed by a method call (including `isnothing`) makes
# Julia union-split with a runtime `isa(v, OneOf{<:Union{...}})` check, which goes through the
# (slow) general subtyping algorithm. To avoid that, we read the field once into a local, test
# it with the `===` builtin, and read its `name` once. The `let` block keeps the locals from
# clashing with other generated code / other oneof fields in the same message.
function print_oneof_let_header(io, fs::OneOfType)
    println(io, "    let oneof = x.$(safename(fs)), oneof_name = oneof === nothing ? nothing : oneof.name")
    println(io, "        if oneof === nothing;")
end

function print_field_encode_expr(io, fs::OneOfType, ctx::Context)
    print_oneof_let_header(io, fs)
    for f in fs.fields
        println(io, "        elseif oneof_name === :", jl_fieldname(f))
        println(io, "    " ^ 3, "PB.encode(e, $(f.number), oneof[]::$(jl_typename(f, ctx))$(_encoding_arg(f)))")
    end
    println(io, "        end")
    println(io, "    end")
end

function generate_encode_method(io, t::MessageType, ctx::Context)
    println(io, "function PB.encode(e::PB.AbstractProtoEncoder, x::$(safename(t)))")
    println(io, "    initpos = position(e.io)")
    for field in t.fields
        print_field_encode_expr(io, field, ctx)
    end
    println(io, "    return position(e.io) - initpos", )
    println(io, "end")
end


function print_field_encoded_size_expr(io, f::Union{FieldType,GroupType}, ctx::Context)
    print(io, "    ")
    is_optional = _needs_encoding_condition(f, ctx)
    is_optional && print(io, encode_condition(f, ctx), " && (")
    print(io, "encoded_size += PB._encoded_size(x.$(jl_fieldname(f)), $(f.number)$(_encoding_arg(f)))")
    println(io, is_optional ? ")" : "")
end

function print_field_encoded_size_expr(io, fs::OneOfType, ctx::Context)
    print_oneof_let_header(io, fs)
    for f in fs.fields
        println(io, "        elseif oneof_name === :", jl_fieldname(f))
        println(io, "    " ^ 3, "encoded_size += PB._encoded_size(oneof[]::$(jl_typename(f, ctx)), $(f.number)$(_encoding_arg(f)))")
    end
    println(io, "        end")
    println(io, "    end")
end

function generate__encoded_size_method(io, t::MessageType, ctx::Context)
    println(io, "function PB._encoded_size(x::$(safename(t)))")
    println(io, "    encoded_size = 0")
    for field in t.fields
        print_field_encoded_size_expr(io, field, ctx)
    end
    println(io, "    return encoded_size")
    println(io, "end")
end
