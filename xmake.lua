set_languages("c++20")
set_version("1.2.6")

-- Termux/Android: xmake may resolve system fmt/spdlog/abseil whose include
-- dir is $PREFIX/include. Added as `-isystem`, that dir shadows libc++'s
-- C wrappers (<string.h>, <math.h>, ...). Treat external package headers as
-- normal `-I` so the compiler keeps its own libc++ search order.
if os.getenv("PREFIX") then
    set_policy("package.include_external_headers", false)
end

-- MSVC has no gcov runtime, so only add the coverage mode where it can work.
if is_plat("windows") then
    add_rules("mode.debug", "mode.release")
else
    add_rules("mode.debug", "mode.release", "mode.coverage")
end

add_requires("fmt >= 12.1.0", "doctest", "nanobench")
add_requires("spdlog v1.17.0", {configs = {fmt_external = true}})

-- ---------------------------------------------------------------------------
-- Options (mirror the CMake configuration)
-- ---------------------------------------------------------------------------
option("tests")
    set_default(true)
    set_showmenu(true)
    set_description("Build the doctest suite")

option("benchmarks")
    set_default(false)
    set_showmenu(true)
    set_description("Build the nanobench micro-benchmarks")

option("native")
    set_default(false)
    set_showmenu(true)
    set_description("Tune release builds for the host CPU")

-- Coverage is gcov-based (GCC/Clang). MSVC has no gcov runtime, so warn instead
-- of silently pretending the build is instrumented.
if is_mode("coverage") and is_plat("windows") then
    print("warning: coverage mode requires GCC/Clang (gcov); MSVC builds will not be instrumented")
end

-- xmake scopes root-level target settings to the most recent option(), so the
-- settings shared by every target live here and are applied inside each target.
function project_settings()
    add_includedirs("include")

    if is_mode("release") then
        if is_plat("windows") then
            add_cxflags("/GL", {force = true})
            add_ldflags("/LTCG", {force = true})
        elseif is_plat("linux") then
            add_cxflags("-flto", {force = true})
            add_ldflags("-flto", {force = true})
        end
    end

    -- Host-native tuning is opt-in: it makes binaries non-portable and builds
    -- non-reproducible, so it is off by default.
    if is_plat("linux") then
        set_warnings("all", "error")
        -- Termux/Android ships its libc++ headers under $PREFIX
        local prefix = os.getenv("PREFIX")
        if prefix then
            add_cxflags("-Wno-unused-command-line-argument", {force = true})
            add_sysincludedirs(prefix .. "/include/c++/v1", {public = true})
        end
        if is_mode("release") and has_config("native") then
            add_cxflags("-march=native", "-mtune=native", {force = true})
        end

        -- xmake embeds an rpath for packages it installs itself, but not for
        -- packages resolved from the system (e.g. fmt/spdlog provided by an
        -- activated conda environment). Without an rpath, binaries linked
        -- against those shared libraries fail to start with "cannot open
        -- shared object file". Reuse each package's link directories as
        -- runtime search directories so `xmake run test_recti` works without
        -- requiring LD_LIBRARY_PATH.
        on_load(function (target)
            for _, pkgname in ipairs(table.wrap(target:get("packages"))) do
                local pkg = target:pkg(pkgname)
                local linkdirs = pkg and pkg:get("linkdirs")
                if linkdirs then
                    target:add("rpathdirs", linkdirs)
                end
            end
        end)
    elseif is_plat("windows") then
        add_cxflags("/EHsc /utf-8 /W4 /WX /wd4702", {force = true})
        add_ldflags("/FORCE:MULTIPLE", {force = true})
        if is_mode("release") and has_config("native") then
            add_cxflags("/arch:AVX2", {force = true})
        end
    end
end

-- ---------------------------------------------------------------------------
-- Library target
-- ---------------------------------------------------------------------------
target("Recti")
    set_kind("static")
    add_files("source/*.cpp")
    add_packages("fmt", "spdlog")
    add_headerfiles("include/(recti/**.hpp)")
    add_includedirs("include", {public = true})
    add_rules("utils.install.cmake_importfiles")
    project_settings()

-- ---------------------------------------------------------------------------
-- Tests
-- ---------------------------------------------------------------------------
if has_config("tests") then
    target("test_recti")
        set_kind("binary")
        add_deps("Recti")
        add_includedirs("../lds-cpp/include", {public = true})
        add_files("test/source/*.cpp")
        add_packages("doctest", "fmt", "spdlog")
        add_tests("default")
        project_settings()
end

-- ---------------------------------------------------------------------------
-- Benchmarks: one target per bench/*.cpp, matching the CMake glob
-- ---------------------------------------------------------------------------
if has_config("benchmarks") then
    for _, bench_file in ipairs(os.files("bench/*.cpp")) do
        local bench_name = path.basename(bench_file)
        target(bench_name)
            set_kind("binary")
            add_deps("Recti")
            add_includedirs("experiments", {public = true})
            add_files(bench_file)
            add_packages("nanobench", "fmt", "spdlog")
            project_settings()
    end
end

-- ---------------------------------------------------------------------------
-- Experiments / example executable
-- ---------------------------------------------------------------------------
target("steiner_forest_grid")
    set_kind("binary")
    add_files("experiments/steiner_forest_grid.cpp")
    project_settings()
