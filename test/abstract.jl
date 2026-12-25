# check that the traits determine which accessor functions are defined

TYPES = vcat(subtypes(AbstractContinuousSystem), subtypes(AbstractDiscreteSystem))
TRAITS = (islinear, isaffine, ispolynomial, isblackbox, isnoisy, iscontrolled, isconstrained,
          isparametric)

_issecondorder(T) = startswith(string(nameof(T)), "SecondOrder")

@testset "Traits are defined" begin
    for T in TYPES, f in TRAITS
        @test hasmethod(f, Tuple{T}) && hasmethod(f, Tuple{Type{T}})
    end
end

@testset "Accessors are defined iff traits hold" begin
    rules = [(statedim, _ -> true),
             (inputdim, _ -> true),
             (noisedim, _ -> true),
             (stateset, T -> isconstrained(T)),
             (inputset, T -> isconstrained(T) && iscontrolled(T)),
             (noiseset, T -> isconstrained(T) && isnoisy(T)),
             (state_matrix, T -> islinear(T) || isaffine(T)),
             (input_matrix, T -> (islinear(T) || isaffine(T)) && iscontrolled(T)),
             (noise_matrix, T -> (islinear(T) || isaffine(T)) && isnoisy(T)),
             (affine_term, T -> isaffine(T)),
             (mapping, T -> isblackbox(T) || ispolynomial(T))]
    for (f, cond) in rules, T in TYPES
        # second-order systems have no state matrix (see `mass_matrix` etc. instead)
        f == state_matrix && _issecondorder(T) && continue
        # TODO `SecondOrderConstrained*` has an input set but is not controlled
        f == inputset &&
            nameof(T) in (:SecondOrderConstrainedContinuousSystem,
                          :SecondOrderConstrainedDiscreteSystem) && continue
        @test hasmethod(f, Tuple{T}) == cond(T)
    end
end

@testset "Undefined accessors throw" begin
    s = LinearContinuousSystem(hcat(1.0))
    @test_throws MethodError stateset(s)
    @test_throws MethodError inputset(s)
    @test_throws MethodError input_matrix(s)
    @test_throws MethodError affine_term(s)
    @test_throws MethodError mapping(s)
end
