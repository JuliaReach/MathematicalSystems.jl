# ========================
# @map macro
# ========================

"""
    map(ex, args)

Return an instance of the map type corresponding to the given expression.

### Input

- `ex`   -- an expression defining the map, in the form of an anonymous function
- `args` -- additional optional arguments

### Output

A map that best matches the given expression.

### Examples

Let us first create a linear map using this macro:

```jldoctest
julia> @map x -> [1 0; 0 0]*x
LinearMap{Int64, Matrix{Int64}}([1 0; 0 0])
```

We can create an affine system as well:

```jldoctest
julia> @map x -> [1 0; 0 0]*x + [2, 0]
AffineMap{Int64, Matrix{Int64}, Vector{Int64}}([1 0; 0 0], [2, 0])
```

Additional arguments can be passed to `@map` using the function-call form, i.e.
separating the arguments by commas, and using parentheses around the macro call.
For example, an identity map of dimension 5 can be defined as:

```jldoctest
julia> @map(x -> x, dim=5)
IdentityMap(5)
```
A state constraint on such map can be specified passing the additional argument
`x ∈ X`.

An identity map can alternatively be created by giving a the size of the identity
matrix as `Id(n)`, for example:

```jldoctest
julia> @map x -> Id(5)*x
IdentityMap(5)
```
"""
macro map(ex, args...)
    dimension = nothing
    x = (ex.args)[1]
    rhs = (ex.args)[2].args[2]
    if x == rhs
        # identity map, eg: @map(x -> x, dim=2)
        dimension = @match args[1] begin
            Expr(:kw, :dim, d) || Expr(:(=), :dim, d) ||
            Expr(:call, :(:), :dim, d) => d
            _ => throw(ArgumentError("cannot parse dimension of identity map"))
        end

        # constrained identity map: @map(x -> x, dim=2, x ∈ X)
        if length(args) > 1
            X = @match args[2] begin
                :($_ ∈ $X) => X
                _ => nothing
            end
            if X !== nothing
                return Expr(:call, ConstrainedIdentityMap, esc(:($(dimension))), esc(:($(X))))
            end
        end
        return Expr(:call, IdentityMap, esc(:($(dimension))))
    end

    return throw(ArgumentError("unable to match the given expression to a known map type"))
end

macro map(ex)
    x = (ex.args)[1]
    rhs = (ex.args)[2].args[2]

    #! format: off
    @match rhs begin
        # x -> Id(n)*x
        # (this rule is more specific than x -> Ax so it should come before it)
        :(Id($n) * $xvar) && if xvar == x end =>
            return Expr(:call, IdentityMap, esc(n))

        # x -> Ax + b
        :($A * $xvar + $b) && if xvar == x end =>
            return Expr(:call, AffineMap, esc(A), esc(b))

        # x -> Ax
        :($A * $xvar) && if xvar == x end =>
            return Expr(:call, LinearMap, esc(A))

        _ => nothing
    end
    #! format: on

    return throw(ArgumentError("unable to match the given expression to a known map type"))
end

# ========================
# @system macro
# ========================

const TYPES_CONTINUOUS = subtypes(AbstractContinuousSystem)
const FIELDS_CONTINUOUS = fieldnames.(TYPES_CONTINUOUS)

const TYPES_DISCRETE = subtypes(AbstractDiscreteSystem)
const FIELDS_DISCRETE = fieldnames.(TYPES_DISCRETE)

types_table(::Type{AbstractContinuousSystem}) = TYPES_CONTINUOUS
types_table(::Type{AbstractDiscreteSystem}) = TYPES_DISCRETE

fields_table(::Type{AbstractContinuousSystem}) = FIELDS_CONTINUOUS
fields_table(::Type{AbstractDiscreteSystem}) = FIELDS_DISCRETE

"""
    _corresponding_type(AT::Type{<:AbstractSystem}, fields::Tuple)

Return the system type whose field names match those in `fields`.

### Input

- `AT`     -- abstract system type, which can be either `AbstractContinuousSystem`
              or `AbstractDiscreteSystem`
- `fields` -- tuple of field names

### Output

The system type (either discrete or continuous, depending on `AT`) whose fields
names correspond to those in `fields`, or an error if the `fields` do not match
any known system type.

### Examples

```jldoctest
julia> using MathematicalSystems: _corresponding_type

julia> _corresponding_type(AbstractContinuousSystem, ((:A),))
LinearContinuousSystem

julia> _corresponding_type(AbstractContinuousSystem, ((:A), (:B), (:X), (:U)))
ConstrainedLinearControlContinuousSystem
```
"""
function _corresponding_type(AT::Type{<:AbstractSystem}, fields::Tuple)
    TYPES = types_table(AT)
    FIELDS = fields_table(AT)
    idx = findall(x -> issetequal(fields, x), FIELDS)
    if isempty(idx)
        throw(ArgumentError("the entry $(fields) does not match a " *
                            "`MathematicalSystems.jl` structure"))
    end
    @assert length(idx) == 1 "found more than one compatible system type"
    return TYPES[idx][1]
end

"""
    _normalize_kw(ex)

Change a keyword expression to a plain equal-sign expression.

### Input

- `ex` -- an expression

### Output

If `ex` has head `:kw`, return a new expression with head `:(=)` and the
same arguments. Else, return `ex` with no change.

### Notes

Julia parses `dim = 3` two ways. Inside a call, as in `@macro(dim = 3)`, it
uses head `:kw`. On its own, as in `@macro dim = 3`, it uses head `:(=)`.
This function makes both forms match the same MLStyle pattern,
`:(\$lhs = \$rhs)`.
"""
_normalize_kw(ex) = (ex isa Expr && ex.head === :kw) ? Expr(:(=), ex.args...) : ex

"""
    _capture_dim(expr)

Return the tuple containing the dimension(s) in `expr`.

### Input

- `expr` -- symbolic expression that can be of any of the following forms:

    - `:x` or `:(x)` -- state dimension
    - `:(x, u)`      -- state and input dimension
    - `:(x, u, w)`   -- state, input and noise dimensions

### Output

- The scalar `x` if `expr` specifies the state dimension.
- The vector `[x, u]` if `expr` specifies state and input dimension.
- The vector `[x, u, w]` if `expr` specifies state, input and noise dimensions.
"""
function _capture_dim(expr)
    return @match expr begin
        Expr(:tuple, x, u, w) => [x, u, w]
        Expr(:tuple, x, u)    => [x, u]
        _                     => expr
    end
end

"""
    is_equation(expr)

Return `true` if the given expression `expr` corresponds to an equation `lhs = rhs`
and `false` otherwise. This function just detects the presence of the symbol `=`.

### Input

- `expr` -- expression

### Output

A `Bool` indicating whether `expr` is an equation or not.
"""
function is_equation(expr)
    return @match expr begin
        :($_ = $_) => true
        _          => false
    end
end

# returns `(equation, AT, state)` if `expr` if the given expression `expr`
# corresponds to a dynamic equation, either of the form `x⁺ = rhs` or `x' = rhs`
# in the former case `AT = AbstractDiscreteSystem` and in the latter
# `AT = AbstractContinuousSystem`. `equation` is `x = rhs` where the superscript
# is stripped from the expression and the state corresponds to `x`,
# otherwise, return `(nothing, nothing, nothing)`
# Additionally, the `lhs` can be in the form `E*x'` or `E*x⁺` where `E` can be
# any variable name.
function strip_dynamic_equation(expr)
    expr_str = string(expr)
    stripped_equation = ""
    if occursin("'", expr_str)
        AT = AbstractContinuousSystem
        stripped_equation = replace(expr_str, "'" => "")
    elseif occursin("⁺", expr_str)
        AT = AbstractDiscreteSystem
        stripped_equation = replace(expr_str, "⁺" => "")
    end
    stripped_expr = Meta.parse(stripped_equation)
    # check if `stripped_expr` is an equation and extract `lhs` and `rhs` if so
    eq_parts = @match stripped_expr begin
        :($lhs = $rhs) => (lhs, rhs)
        _              => nothing
    end
    if eq_parts === nothing
        return (nothing, nothing, nothing)
    end
    @assert @isdefined AT
    lhs = eq_parts[1]

    # extract the name of the state variable from the lhs
    state = @match lhs begin
        :($E * $x) => x
        x          => x
    end
    return (stripped_expr, AT, state)
end

"""
    _detect_input_var(stripped)

Find the input variable in a dynamic equation.

### Input

- `stripped` -- a dynamic equation with the `'` or `⁺` symbol removed, e.g.
  `:(x = A * x + B * u)`

### Output

The input variable symbol, e.g. `:u`, if `stripped` matches a known
pattern: `A*x + B*u`, `x + B*u`, `f(x, u)`, or the same forms with an added
`+ c` term. Return `nothing` if no pattern matches.

### Notes

The pattern `f(x, u)` also matches `x + u`, `x - u`, and `x*u`. In those
three cases, the second variable is not an input, so this function returns
`nothing` instead of `u`.
"""
function _detect_input_var(stripped)
    #! format: off
    return @match stripped begin
        :($x1 = $A * $x2 + $B * $u) && if x1 == x2 end       => u
        :($x1 = $x2 + $B * $u) && if x1 == x2 end            => u
        :($x1 = $A * $x2 + $B * $u + $c) && if x1 == x2 end  => u
        :($x1 = $x2 + $B * $u + $c) && if x1 == x2 end       => u
        :($x1 = $f($x2, $u)) && if x1 == x2 end              => begin
            if f === :+ || f === :- || f === :*
                # pattern f(x, u) also catches the cases:
                # x + u, x - u and x*u
                # where u doesn't necessarily need to be the input
                nothing
            else
                u
            end
        end
        _                                                    => nothing
    end
    #! format: on
end

function _parse_system(exprs::NTuple{N,Expr}) where {N}
    # define default dynamic equation, unknown abstract system type,
    # and empty list of constraints
    dynamic_equation = nothing
    AT = nothing
    constraints = Vector{Expr}()

    # define defaults for state, noise and input symbol and default dimension
    default_input_var = :u
    default_noise_var = :w
    state_var = nothing
    input_var = nothing
    noise_var = nothing
    dimension = nothing
    initial_state = nothing # for initial-value problems
    parametric = false

    # main loop to parse the subexpressions in exprs
    for ex in exprs
        ex = _normalize_kw(ex)

        if is_equation(ex)  # parse an equation
            (stripped, abstract_system_type, subject) = strip_dynamic_equation(ex)
            if !isnothing(subject)
                dynamic_equation = stripped
                state_var = subject
                AT = abstract_system_type
                # if the stripped system has the structure x = A*x + B*u or
                # one of the other patterns, handle u as input variable
                detected = _detect_input_var(stripped)
                if detected !== nothing
                    input_var = detected
                end

            else
                @match ex begin
                    :(dim = $d) || :(dims = $d) => begin  # COV_EXCL_LINE
                        dimension = _capture_dim(d)
                    end
                    :(input = $u) || :($u = input) => begin  # COV_EXCL_LINE
                        input_var = u
                    end
                    :(noise = $w) || :($w = noise) => begin  # COV_EXCL_LINE
                        noise_var = w
                    end
                    # `x(0) = X0` is parsed by Julia as a short-form function
                    # definition, i.e. the right-hand side is wrapped in a block
                    Expr(:(=), Expr(:call, x, 0), Expr(:block, _, X0)) => begin  # COV_EXCL_LINE
                        if x != state_var
                            throw(ArgumentError("the initial state assignment, $x(0), does " *
                                                "not correspond to the state variable $state_var"))
                        end
                        initial_state = X0
                    end
                    _ => throw(ArgumentError("could not properly parse the equation $ex; " *
                                             "see the documentation for valid examples"))
                end
            end

        else
            @match ex begin
                :($x(0) ∈ $X0) => begin  # COV_EXCL_LINE
                    if x != state_var
                        throw(ArgumentError("the initial state assignment, $x(0), does " *
                                            "not correspond to the state variable $state_var"))
                    end
                    initial_state = X0
                end

                :(A ∈ $S) => begin  # COV_EXCL_LINE
                    parametric = true
                    push!(constraints, ex)  # parse a constraint
                end

                :($v ∈ $S) => begin  # COV_EXCL_LINE
                    push!(constraints, ex)  # parse a constraint
                end

                Expr(:call, :(:), :input, u) ||
                Expr(:call, :(:), u, :input) => begin  # COV_EXCL_LINE
                    input_var = u  # parse an input symbol
                end

                Expr(:call, :(:), :noise, w) ||
                Expr(:call, :(:), w, :noise) => begin  # COV_EXCL_LINE
                    noise_var = w  # parse a noise symbol
                end

                Expr(:call, :(:), :dim, d) ||
                Expr(:call, :(:), :dims, d) => begin  # COV_EXCL_LINE
                    dimension = _capture_dim(d)  # parse a dimension
                end

                _ => throw(ArgumentError("the expression $ex could not be parsed; " *
                                         "see the documentation for valid examples"))
            end
        end
    end

    # error handling for the given equations
    isnothing(dynamic_equation) && throw(ArgumentError("the dynamic equation was not found"))

    # error handling for the given set constraints
    nsets = length(constraints)
    nsets > 4 && throw(ArgumentError("cannot parse $nsets set constraints"))

    # error handling for variable names
    isnothing(state_var) && throw(ArgumentError("the state variable was not found"))
    got_input_var = !isnothing(input_var)
    got_noise_var = !isnothing(noise_var)
    if got_input_var && (state_var == input_var)
        throw(ArgumentError("state and input variables have the same name `$(state_var)`"))
    elseif got_noise_var && (state_var == noise_var)
        throw(ArgumentError("state and noise variables have the same name `$(state_var)`"))
    elseif got_input_var && got_noise_var && (input_var == noise_var)
        throw(ArgumentError("input and noise variables have the same name `$(input_var)`"))
    end

    # assign default values
    if !got_input_var
        input_var = default_input_var
    end
    if !got_noise_var
        noise_var = default_noise_var
    end

    return dynamic_equation, AT, constraints,
           state_var, input_var, noise_var, dimension, initial_state, parametric
end

"""
    extract_dyn_equation_parameters(equation, state, input, noise, dim, AT)

Extract the value and field parameter from the dynamic equation `equation` according
to the variable `state`, `input` and `noise`.

For the right-hand side of the dynamic equation, this function returns a vector of tuples
containing some elements from the list
- `(:A_user, :A)`
- `(:B_user, :B)`
- `(:c_user, :c)`
- `(:D_user, :D)`
- `(:f_user, :f)`
- `(:statedim_user :statedim)`
- `(:inputdim_user :inputdim)`
- `(:noisedim_user :noisedim)`
and for the left-hand side, it returns either an empty vector `Any[]` or
`[(:E_user, :E)]` where the first argument of the tuple corresponds to the value
and the second argument of the tuple corresponds to the field parameter.

### Input

- `equation` -- dynamic equation
- `state`    -- state variable
- `input`    -- input variable
- `noise`    -- noise variable
- `dim`      -- dimensionality
- `AT`       -- abstract system type

### Output

Two arrays of tuples containing the value and field parameters for the right-hand
and left-hand side of the dynamic equation `equation`.
"""
function extract_dyn_equation_parameters(equation, state, input, noise, dim, AT)
    (lhs, rhscode) = @match equation begin
        :($l = $r) => (l, r)
    end
    lhs_params = Vector{Tuple{Any,Symbol}}()
    rhs_params = Vector{Tuple{Any,Symbol}}()
    # if a * is used on the lhs, the rhs is a code-block
    rhs = @match lhs begin
        :($E * $x) => begin
            push!(lhs_params, (E, :E))
            rhscode.args[end]
        end
        _          => rhscode
    end

    # Classify the rhs structure
    #! format: off
    rhs_type = @match rhs begin
        Expr(:call, :+, _...)                                   => :sum
        Expr(:call, f, _...) && if f !== :(*) && f !== :(-) end => :funcall
        _                                                       => :term
    end
    #! format: on

    # if rhs is parsed as addition => affine system which is controlled, noisy or both
    if rhs_type === :sum
        # parse summands of rhs and add * if needed
        summands = add_asterisk.(rhs.args[2:end], Ref(state), Ref(input), Ref(noise))
        push!(rhs_params, extract_sum(summands, state, input, noise)...)

        # if rhs is a function call except `*` or `-` => black-box system
    elseif rhs_type === :funcall
        # the dimension argument needs to be a iterable
        isnothing(dim) &&
            throw(ArgumentError("for a blackbox system, the dimension has to be defined"))
        if dim isa Symbol
            dim_vec = [dim]
        else
            dim_vec = [dim...]
        end
        push!(rhs_params, extract_blackbox_parameter(rhs, dim_vec)...)

        # if rhs is a single term => affine system (e.g. A*x, Ax, 2x, x or 0)
    else
        # if not specified, assume dim = 1
        dim = isnothing(dim) ? 1 : dim
        if rhs == state  # => rhs = x
            if AT == AbstractDiscreteSystem
                push!(rhs_params, (dim, :statedim))
            elseif AT == AbstractContinuousSystem
                push!(rhs_params, (Id(dim), :A))
            end
        elseif rhs == :(0) && AT == AbstractContinuousSystem # x' = 0
            push!(rhs_params, (dim, :statedim))
        else
            neg_var = @match rhs begin
                :(-$var) => var
                _        => nothing
            end
            if neg_var !== nothing # => rhs = -x
                if state == neg_var
                    push!(rhs_params, (-1.0 * Id(dim), :A))
                end
            else
                rhs = add_asterisk(rhs, state, input, noise)
                mul = @match rhs begin
                    :($array * $var) => (array, var)
                    _                => nothing
                end
                if mul !== nothing
                    (array, var) = mul
                    if state == var # rhs = A_x_ or rhs= A_*x_
                        value = tryparse(Float64, string(array))
                        if isnothing(value) # e.g. => rhs = Ax
                            push!(rhs_params, (array, :A))
                        else # => e.g., rhs = 2x
                            push!(rhs_params, (value * Id(dim), :A))
                        end
                    else
                        throw(ArgumentError("if there is only one term on the " *
                                            "right-hand side, the state needs to be contained"))
                    end
                end
            end
        end
    end
    return lhs_params, rhs_params
end

"""
    add_asterisk(summand, state::Symbol, input::Symbol, noise::Symbol)

Checks if expression `summand` contains `state`, `input` or `noise` at its end.
If so, a multiplication expression, e.g. `Expr(:call, :*, :A, :x) is created.
If not, `summand` is returned.

### Input

- `summand` -- expressions
- `state`   -- state variable
- `input`   -- input variable
- `noise`   -- noise variable

### Output

Multiplication expression or symbol.

### Example

```jldoctest
julia> using MathematicalSystems: add_asterisk

julia> add_asterisk(:(A1*x), :x, :u, :w)
:(A1 * x)

julia> add_asterisk(:(c1), :x, :u, :w)
:c1

julia> add_asterisk(:(Ax1), :x1, :u, :w)
:(A * x1)

julia> add_asterisk(:(Awb), :x1, :u, :wb)
:(A * wb)

julia> add_asterisk(:(A1u), :x, :u, :w)
:(A1 * u)

julia> add_asterisk(:(A1ub), :x, :u, :w)
:A1ub
```
"""
function add_asterisk(summand, state::Symbol, input::Symbol, noise::Symbol)
    is_product = @match summand begin
        :($_ * $_) => true
        _          => false
    end
    if is_product
        return summand
    end

    str = string(summand)
    statestr = string(state)
    lenstate = length(statestr)
    inputstr = string(input)
    leninput = length(inputstr)
    noisestr = string(noise)
    lennoise = length(noisestr)

    # if summand contains the state, input or noise variable at the end and has
    # one or more additional characters (i.e. length(str) > length(state) for the state)
    # a `*` is added in between
    if lenstate < length(str) && str[(end - lenstate + 1):end] == statestr
        return Meta.parse(string(str[1:(end - length(statestr))], "*", state))

    elseif leninput < length(str) && str[(end - leninput + 1):end] == inputstr
        return Meta.parse(string(str[1:(end - length(inputstr))], "*", input))

    elseif lennoise < length(str) && str[(end - lennoise + 1):end] == noisestr
        return Meta.parse(string(str[1:(end - length(noisestr))], "*", noise))

    else # summand is returned which is either a constant term or the state, input or noise variable
        return summand
    end
end

function _system_matrix(A::AbstractMatrix)
    return A
end

function _system_matrix(x)
    return hcat(x)
end

"""
    extract_sum(summands, state::Symbol, input::Symbol, noise::Symbol)

Extract the variable name and field name for every element of `summands` which
corresponds to the elements of the right-hand side of an affine system.

### Input

- `summands` -- array of expressions
- `state`    -- state variable
- `input`    -- input variable
- `noise`    -- noise variable

### Output

Array of tuples of symbols with variable name and field name.

### Example

```jldoctest
julia> using MathematicalSystems: extract_sum

julia> extract_sum([:(A1*x)], :x, :u, :w)
1-element Vector{Tuple{Any, Symbol}}:
 (:(MathematicalSystems._system_matrix(A1)), :A)

julia> extract_sum([:(A1*x), :(B1*u), :c], :x, :u, :w)
3-element Vector{Tuple{Any, Symbol}}:
 (:(MathematicalSystems._system_matrix(A1)), :A)
 (:(MathematicalSystems._system_matrix(B1)), :B)
 (:(vcat(c)), :c)

julia> extract_sum([:(A1*x7), :( B1*u7), :( B2*w7)], :x7, :u7, :w7)
3-element Vector{Tuple{Any, Symbol}}:
 (:(MathematicalSystems._system_matrix(A1)), :A)
 (:(MathematicalSystems._system_matrix(B1)), :B)
 (:(MathematicalSystems._system_matrix(B2)), :D)
```

### Notes

If an element of `summands` is a multiplication expression `lhs*rhs`,
return `lhs` as variable name and `:A` as field name if `rhs==state`,
`:B` as field name if `rhs==input` and `:D` as field name if `rhs==noise`.

If an element of `summands` is a symbol, and not equal to `input` or `noise`,
the symbol is the variable name and the field name is `:c`. If it is equal to
`input`, the variable name is a `IdentityMultiple(I,state_dim)` where `state_dim`
is extracted from the state matrix (i.e. take the symbol `lhs` of `lhs*rhs` where
`rhs==state` which corresponds to the state matrix and generate the expression
`state_dim = size(lhs,1)` which is evaluated in the scope where `@system` is called)
and the field name is `:B`.

Similarly, if the element is equal to `noise`, the variable name is
`IdentityMultiple(I, state_dim)` and the field name is `:D`.
"""
function extract_sum(summands, state::Symbol, input::Symbol, noise::Symbol)
    params = Tuple{Any,Symbol}[]
    state_dim = 1
    got_state_dim = false

    num_state_assignments = 0
    num_input_assignments = 0
    num_noise_assignments = 0
    num_const_assignments = 0

    for summand in summands
        @match summand begin
            :($array * $var) => begin
                if state == var
                    push!(params, (Expr(:call, GlobalRef(@__MODULE__, :_system_matrix), array), :A))
                    # obtain "state_dim" for later using in IdentityMultiple
                    state_dim = Expr(:call, :size, :($array), 1)
                    got_state_dim = true
                    num_state_assignments += 1

                elseif input == var
                    push!(params, (Expr(:call, GlobalRef(@__MODULE__, :_system_matrix), array), :B))
                    num_input_assignments += 1

                elseif noise == var
                    push!(params, (Expr(:call, GlobalRef(@__MODULE__, :_system_matrix), array), :D))
                    num_noise_assignments += 1

                else
                    throw(ArgumentError("in the dynamic equation, the expression " *
                                        "$summand does not contain the state $state, the input $input " *
                                        "or the noise term $noise"))
                end
            end

            array => begin  # COV_EXCL_LINE
                identity = :(Id($state_dim))
                # if array == variable: field value equals identity
                if state == array
                    push!(params, (identity, :A))
                    num_state_assignments += 1
                elseif input == array
                    push!(params, (identity, :B))
                    num_input_assignments += 1
                elseif noise == array
                    push!(params, (identity, :D))
                    num_noise_assignments += 1
                else
                    push!(params, (Expr(:call, :vcat, array), :c))
                    num_const_assignments += 1
                end
            end
        end
    end
    num_const_assignments > 1 && throw(ArgumentError("there is more than one constant term"))
    num_state_assignments > 1 && throw(ArgumentError("there is more than one state term `$state`"))
    num_input_assignments > 1 && throw(ArgumentError("there is more than one input term `$input`"))
    num_noise_assignments > 1 && throw(ArgumentError("there is more than one noise term `$noise`"))

    return params
end

# Extract the variable name of the function of the rhs of an equation if it has
# the form `f_(x_)`, `f_(x_,u_)` or `f_(x_,u_,w_)`.
# In addition to the variable name of the function and the field name `:f`,
# depending on the number of input arguments, the field names `:statedim`, `:inputdim`
# and `:noisedim` with corresponding variable names (which are the number of state,
# input and noise dimensions provided as input to the macro) is returned.
function extract_blackbox_parameter(rhs, dim::AbstractVector)
    return @match rhs begin
        :($f($x)) => begin
            @assert length(dim) == 1
            [(f, :f), (dim[1], :statedim)]
        end
        :($f($x, $u)) => begin  # COV_EXCL_LINE
            @assert length(dim) == 2
            [(f, :f), (dim[1], :statedim),
             (dim[2], :inputdim)]
        end
        :($f($x, $u, $w)) => begin  # COV_EXCL_LINE
            @assert length(dim) == 3
            [(f, :f), (dim[1], :statedim),
             (dim[2], :inputdim),
             (dim[3], :noisedim)]
        end
    end
end

# Take the vectors of tuples providing the variable and fields names for the
# lhs, the rhs and the sets, combine them, and return a vector of field names
# and a vector of variable names.
function constructor_input(lhs, rhs, set, parametric)
    rhs_fields = [tuple[2] for tuple in rhs]
    lhs_fields = [tuple[2] for tuple in lhs]
    set_fields = [tuple[2] for tuple in set]
    (length(unique(set_fields)) != length(set_fields)) &&
        throw(ArgumentError("There is some ambiguity in the set definition"))
    rhs_var_names = [tuple[1] for tuple in rhs]
    lhs_var_names = [tuple[1] for tuple in lhs]
    set_var_names = [tuple[1] for tuple in set]
    field_names = (rhs_fields..., lhs_fields..., set_fields...)
    var_names = (rhs_var_names..., lhs_var_names..., set_var_names...)
    if parametric
        # strip off normal matrices from expressions (they are just variables)
        if field_names == (:A, :AS)
            field_names = (:AS,)
            @assert var_names == (:A, :AS)
            var_names = (var_names[2],)
        elseif field_names == (:A, :B, :AS, :BS)
            @assert (var_names[3], var_names[4]) == (:AS, :BS)
            field_names = (:AS, :BS)
            var_names = (var_names[3], var_names[4])
        elseif field_names == (:A, :B, :X, :U, :AS, :BS)
            @assert (var_names[3], var_names[4], var_names[5], var_names[6]) == (:X, :U, :AS, :BS)
            field_names = (:AS, :BS, :X, :U)
            var_names = (var_names[5], var_names[6], var_names[3], var_names[4])
        else
            throw(ArgumentError("the entry $(field_names) does not match a " *
                                "parametric `MathematicalSystems.jl` structure"))
        end
    end
    return field_names, var_names
end

# extract the variable name and the field name for a set expression. The method
# checks whether the set belongs to the `state`, `input` or `noise` and returns a
# tuple of symbols where the field name is either `:X`, `:U` or `:W` and
# the variable name is the value parsed as Set
function extract_set_parameter(expr, state, input, noise, parametric) # input => to check set definitions
    if parametric
        #! format: off
        return @match expr begin
            :(A ∈ $S)                       => (S, :AS)
            :(B ∈ $S)                       => (S, :BS)
            :($x ∈ $S) && if x == state end => (S, :X)
            :($u ∈ $S) && if u == input end => (S, :U)
        end
        #! format: on
    end
    return @match expr begin
        :($x ∈ $S) => begin
            if x == state
                return S, :X
            elseif x == input
                return S, :U
            elseif x == noise
                return S, :W
            else
                throw(ArgumentError("$expr is not a valid set constraint definition; it does not " *
                                    "contain the state $state, the input $input or noise term $noise"))
            end
        end
        _ => throw(ArgumentError("the set entry $(expr) does not have the correct form `x_ ∈ X_`"))
    end
end

"""
    _sort(parameters::Vector, order::Tuple)

Filter and sort the vector `parameters` according to `order`.

### Input

- `parameters` -- vector of tuples
- `order`      -- tuple of symbols

### Output

A new vector of tuples corresponding to `parameters` filtered and sorted according
to `order`.

### Examples

```jldoctest
julia> using MathematicalSystems: _sort

julia> parameters= [(:U1, :U), (:X1, :X), (:W1, :W)];

julia> _sort(parameters, (:X, :U, :W))
3-element Vector{Tuple{Any, Symbol}}:
 (:X1, :X)
 (:U1, :U)
 (:W1, :W)

julia>  parameters = [(:const, :c), (:A, :A)];

julia> _sort(parameters, (:A, :B, :c, :D))
2-element Vector{Tuple{Any, Symbol}}:
 (:A, :A)
 (:const, :c)
```

### Notes

`parameters` is a vector that contains tuples whose second element
is considered for the sorting according to `order`.

If a value of `order` is not contained in `parameters`, the corresponding entry of
`order` will be omitted.
"""
function _sort(parameters::Vector{<:Tuple{Any,Symbol}}, order::NTuple{N,Symbol}) where {N}
    order_parameters = Vector{Tuple{Any,Symbol}}()
    for ordered_element in order
        for tuple in parameters
            if tuple[2] == ordered_element
                push!(order_parameters, tuple)
            end
        end
    end
    return order_parameters
end

function _get_system_type(dyn_eq, AT, constr, state, input, noise, dim, parametric)
    lhs, rhs = extract_dyn_equation_parameters(dyn_eq, state, input, noise, dim, AT)
    ordered_rhs = _sort(rhs, (:A, :B, :c, :D, :f, :statedim, :inputdim, :noisedim, :AS, :BS))
    extract_set_parameter.(constr, state, input, noise, parametric)
    ordered_set = _sort(extract_set_parameter.(constr, state, input, noise, parametric),
                        (:X, :U, :W, :AS, :BS))
    field_names, var_names = constructor_input(lhs, ordered_rhs, ordered_set, parametric)
    sys_type = _corresponding_type(AT, field_names)
    return sys_type, var_names
end

"""
    system(expr...)

Return an instance of the system type corresponding to the given expressions.

### Input

- `expr` -- expressions separated by commas which define the dynamic equation,
            the constraint sets or the dimensionality of the system

### Output

A system that best matches the given expressions.

### Notes

**Terms.** The expression `expr` contains one or more of the following sub-expressions:

- dynamic equation, either continuous, e.g.`x' = Ax`, or discrete, e.g. `x⁺ = Ax`
- set constraints, e.g. `x ∈ X`
- input constraints, e.g. `u ∈ U`
- dimensionality, e.g. `dim: (2,1)` or `dim = 1`
- specification of the input variable, e.g. `input: u` or `input = u`
- specification of the noise variable, e,g, `noise: w` or `noise = w`

The macro call is then formed by separating the previous sub-expressions
(which we simply call *terms* hereafter), as in:

```julia
@system(dynamic eq., set constr., input constr., input specif., noise spec., dimens.)
```

The different terms that compose the system's definition do not have to appear in
any particular order. Moreover, the only mandatory term is the dynamic equation;
the other terms are optional and default values may apply depending on the system
type; this is explained next.

**Dynamic equation.** The time derivative in a continuous system is specified
by using `'`, as in `x' = A*x`. A discrete system is specified using `⁺` (which
can be written with the combination of keys `\\^+[TAB]`), as in `x⁺ = A*x`.
Moreover, the asterisk denoting matrix-vector products is optional. For instance,
both `x' = Ax` and `x' = A*x` are parsed as the linear continuous system whose
state matrix is `A`. The matrix is supposed to be defined at the call site.

**Default values.** When the dynamic equation is parsed, the variable on the
left-hand side is interpreted as the state variable. The input variable is by
default `u` and the noise variable is by default `w`. If we want to change the
default name of the input variable, this can be done by adding the term
`input: var` (or equivalently, `input=var)` where `var` corresponds to the new
name of the input variable, eg. `@system(x' = A*x + B*v, input:v)`.
Similarly, a noise variable is specified with `noise: var` or `noise=var`.

**Exceptions.** The following exceptions and particular cases apply:

- If the right-hand side has the form `A*x + B*foo`, `A*x + B*foo + c` or
  `f(x, foo)`, the equation is parsed as a controlled linear (affine) or controlled
  black-box system with input `foo`. Note that in this case, `input` variable does
  not correspond to the default value of `u`, but `foo` is parsed as being the input.

- If the left-hand side contains a multiplicative term in the form `E*x⁺` or `E*x'`,
  the equation is parsed as an algebraic equation and hence gives rise to a descriptor
  system. In this case, the asterisk `*` operator is mandatory.

- Systems of the form `x' = α*x` where `α` is a scalar are parsed as linear
  systems. The default dimension is `1` and `α` is parsed as `Float64`;
  if the system is higher-dimensional, use `dim`, as in `x' = 2x, dim=3`.

### Examples

Let us first create a continuous linear system using this macro:

```jldoctest system_macro
julia> A = [1. 0; 0 1.];

julia> @system(x' = A*x)
LinearContinuousSystem{Float64, Matrix{Float64}}([1.0 0.0; 0.0 1.0])
```

A discrete system is defined by using `⁺`:

```jldoctest system_macro
julia> @system(x⁺ = A*x)
LinearDiscreteSystem{Float64, Matrix{Float64}}([1.0 0.0; 0.0 1.0])
```

Additionally, a set definition `x ∈ X` can be added to create a constrained system.
For example, a discrete controlled affine system with constrained states and
inputs writes as:

```jldoctest system_macro
julia> using LazySets

julia> B = Matrix([1.0 0.5]');

julia> c = [1.0, 1.5];

julia> X = BallInf(zeros(2), 10.0);

julia> U = BallInf(zeros(1), 2.0);

julia> @system(x' = A*x + B*u + c, x ∈ X, u ∈ U)
ConstrainedAffineControlContinuousSystem{Float64, Matrix{Float64}, Matrix{Float64}, Vector{Float64}, BallInf{Float64, Vector{Float64}}, BallInf{Float64, Vector{Float64}}}([1.0 0.0; 0.0 1.0], [1.0; 0.5;;], [1.0, 1.5], BallInf{Float64, Vector{Float64}}([0.0, 0.0], 10.0), BallInf{Float64, Vector{Float64}}([0.0], 2.0))
```
For the creation of a black-box system, the state, input and noise dimensions have
to be defined separately. For a constrained controlled black-box system, the macro
writes as

```jldoctest system_macro
julia> f(x, u) = x + u;

julia> @system(x⁺ = f(x, u), x ∈ X, u ∈ U, dim: (2,2))
ConstrainedBlackBoxControlDiscreteSystem{typeof(f), BallInf{Float64, Vector{Float64}}, BallInf{Float64, Vector{Float64}}}(f, 2, 2, BallInf{Float64, Vector{Float64}}([0.0, 0.0], 10.0), BallInf{Float64, Vector{Float64}}([0.0], 2.0))
```
"""
macro system(expr...)
    try
        dyn_eq, AT, constr, state, input, noise, dim, x0, parametric = _parse_system(expr)
        sys_type, var_names = _get_system_type(dyn_eq, AT, constr, state, input, noise, dim,
                                               parametric)
        sys = Expr(:call, :($sys_type), :($(var_names...)))
        if isnothing(x0)
            return esc(sys)
        else
            ivp = Expr(:call, InitialValueProblem, :($sys), :($x0))
            return esc(ivp)
        end
    catch ex
        if ex isa ArgumentError
            return :(throw($ex))
        else
            throw(ex)
        end
    end
end

"""
    ivp(expr...)

Return an instance of the initial-value problem type corresponding to the given
expressions.

### Input

- `expr` -- expressions separated by commas which define the dynamic equation,
            the constraint sets or the dimensionality of the system, and the set
            of initial states (required)

### Output

An initial-value problem that best matches the given expressions.

### Notes

This macro behaves like the `@system` macro, the sole difference being that in
`@ivp` the constraint on the set of initial states is mandatory. For the technical
details we refer to the documentation of [`@system`](@ref).

The macro can also be called with a `system` argument of type `AbstractSystem`
in the form `@ivp(system, state(0) ∈ initial_set)`.

The initial-state constraint can also be given as an equality, `x(0) = x0`, which
is handled identically to `x(0) ∈ x0` (i.e. `x0` is stored as given, whether it is
a single point or a set).

### Examples

```jldoctest ivp_macro
julia> p = @ivp(x' = -x, x(0) ∈ [1.0]);

julia> typeof(p)
InitialValueProblem{LinearContinuousSystem{Float64, IdentityMultiple{Float64}}, Vector{Float64}}

julia> initial_state(p)
1-element Vector{Float64}:
 1.0

julia> sys = @system(x' = [1 0; 0 1] * x);

julia> @ivp(sys, x(0) ∈ [-1, 1])
InitialValueProblem{LinearContinuousSystem{Int64, Matrix{Int64}}, Vector{Int64}}(LinearContinuousSystem{Int64, Matrix{Int64}}([1 0; 0 1]), [-1, 1])
```

The initial state can equivalently be specified with `=` instead of `∈`:

```jldoctest ivp_macro
julia> q = @ivp(x' = -x, x(0) = [1.0]);

julia> q == p
true
```
"""
macro ivp(expr...)
    try
        # check if the @ivp macro is called with an AbstractSystem argument
        if parses_as_system(expr[1])
            sys = expr[1]
            x0 = @match expr[2] begin
                :($x(0) ∈ $X0) => X0
                # `x(0) = X0` is parsed by Julia as a short-form function
                # definition, i.e. the right-hand side is wrapped in a block
                Expr(:(=), Expr(:call, _, 0), Expr(:block, _, X0)) => X0
                _ => throw(ArgumentError("malformed expression"))
            end
            ivp = Expr(:call, InitialValueProblem, :($(expr[1])), :($x0))
            return esc(ivp)
        else
            dyn_eq, AT, constr, state, input, noise, dim, x0, parametric = _parse_system(expr)
            sys_type, var_names = _get_system_type(dyn_eq, AT, constr, state, input, noise, dim,
                                                   parametric)
            sys = Expr(:call, :($sys_type), :($(var_names...)))
            if isnothing(x0)
                return throw(ArgumentError("an initial-value problem should define the " *
                                           "initial states, but such expression was not found"))
            else
                ivp = Expr(:call, InitialValueProblem, :($sys), :($x0))
                return esc(ivp)
            end
        end
    catch ex
        if ex isa ArgumentError
            return :(throw($ex))
        else
            throw(ex)
        end
    end
end

function parses_as_system(expr)
    # The argument is a system if
    # 1) it is directly defined using @system in the macro call
    #! format: off
    is_system_macro = @match expr begin
        Expr(:macrocall, s, _...) && if s === Symbol("@system") end => true
        _                                                           => false
    end
    #! format: on
    if is_system_macro
        return true
    end
    # 2) it is a variable, i.e. it is not a dynamic equation
    is_eq = @match expr begin
        :($_ = $_) => true
        _          => false
    end
    return !is_eq
end
