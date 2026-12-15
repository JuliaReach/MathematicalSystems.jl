@testset "@ivp for a continuous system" begin
    P1 = @ivp(x' = -x, x(0) ∈ Interval(-1.0, 1.0))
    testSystem = InitialValueProblem(LinearContinuousSystem(Id(1, -1.0)), Interval(-1, 1))
    @test P1 == testSystem
    # throw error if x(0) is not defined
    @test_throws ArgumentError @ivp(x' = -x)

    sys = @system(x' = -x)
    P2 = @ivp(sys, x(0) ∈ Interval(-1.0, 1.0))
    @test P2 == testSystem
    P3 = @ivp(@system(x' = -x), x(0) ∈ Interval(-1.0, 1.0))
    @test P3 == testSystem

    # the initial-state constraint can equivalently be given with `=`
    P4 = @ivp(x' = -x, x(0) = Interval(-1.0, 1.0))
    @test P4 == testSystem
    P5 = @ivp(sys, x(0) = Interval(-1.0, 1.0))
    @test P5 == testSystem
    # initial state assignment doesn't match state variable
    @test_throws ArgumentError @ivp(x' = -x, t(0) = Interval(-1.0, 1.0))
end

@testset "@ivp state in a black-box equation" begin
    f = identity
    U0 = [1]
    @test_throws ArgumentError @ivp(u' = f(xxx), u(0) ∈ U0, dim:1)
    @test system(@ivp(u' = f(u), u(0) ∈ U0, dim:1)) == BlackBoxContinuousSystem(f, 1)
end

@testset "@ivp for constrained parametric control systems" begin
    @static if isdefined(@__MODULE__, :LazySets)
        AS = rand(MatrixZonotope)
        BS = rand(MatrixZonotope)
        U = BallInf(zeros(1), 1.0)
        X = BallInf(zeros(1), 1.0)
        X0 = Interval(-1.0, 1.0)

        P = @ivp(x' = A * x + B * u, x(0) ∈ X0, x ∈ X, u ∈ U, A ∈ AS, B ∈ BS)
        @test P == InitialValueProblem(ConstrainedLinearControlParametricContinuousSystem(AS, BS,
                                                                                          X, U), X0)
        @test inputset(system(P)) == U
    end
end
