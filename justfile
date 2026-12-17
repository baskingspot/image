# image: Image decoders and encoders in Zig with no C: PNG, JPEG, GIF, WebP, TIFF, JPEG XL, and more. `just --list` shows the recipes.
# AGENTS.md holds the working conventions.

markdown := "README.md AGENTS.md CHANGELOG.md THIRD_PARTY.md bench/README.md corpus/README.md docs/slop docs/content docs/config.toml .github"
zig_sources := "src build.zig build.zig.zon test bench/zig docs/slop/results docs/examples"

# The arms `just bench-compare` runs, this package's first; the C arms come
# from bench/c/arms.tsv.

rust_arms := "image-rs zune jxl-oxide"

# Zig never prunes .zig-cache, and on an orb's disk it grows past 30 GB and
# can fill the disk mid-edit, so the recipes that build clear it first when
# it holds `zig_cache_max_gib` or more or the disk is `disk_max_percent`
# full (`cache-guard`).

zig_cache_max_gib := "20"
disk_max_percent := "85"

[private]
default:
    @just --list

# Not under CI: a GitHub runner's disk starts mostly full, and its cache is
# fresh, so clearing it would only slow the run. Clearing is safe only with
# no other build running in this checkout, so run gates one at a time.
[private]
cache-guard:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -n "${CI:-}" ] || [ ! -d .zig-cache ]; then exit 0; fi
    mib=$(du -sm .zig-cache | cut -f1)
    used=$(df --output=pcent . | tail -1 | tr -dc 0-9)
    if [ "$mib" -ge $(({{ zig_cache_max_gib }} * 1024)) ] || [ "$used" -ge {{ disk_max_percent }} ]; then
        echo "cache-guard: .zig-cache holds $mib MiB and the disk is $used% full; clearing .zig-cache" >&2
        rm -rf .zig-cache
    fi

[doc("Unit tests, the guide's examples, oracle comparison tests, and fuzz seeds in Debug")]
[group("test")]
test: cache-guard
    zig build test --summary all

[doc("The same suite in ReleaseSafe, then the unit tests in ReleaseFast")]
[group("test")]
test-release: cache-guard
    zig build test -Doptimize=safe --summary all
    # The unit tests in ReleaseFast too, which leaves `undefined` memory as it
    # was where Debug and ReleaseSafe write 0xaa over it: only there does a
    # result that reads memory never set (an encoder's table left uncleared)
    # vary. Built after ReleaseSafe, not beside it, so one build's compilers
    # run at a time (docs/slop/results/test-memory-20261102.md).
    zig build test-unit -Doptimize=fast --summary all

[doc("Unit tests, the guide's examples, and each fuzz target over its seeds in ReleaseSafe, built for baseline x86-64 and for x86-64-v3, on an x86-64 host")]
[group("test")]
test-cpu: cache-guard
    #!/usr/bin/env bash
    set -euo pipefail
    # A host with AVX-512 takes other vector paths than one without, so a
    # codegen bug in the paths without it passes on such a host. Zig
    # 0.17.0's signed-to-unsigned vector @intCast did, fixed in 0.17.1
    # (docs/slop/results/zig017-20261104.md).
    if [ "$(uname -m)" != x86_64 ]; then
        echo "test-cpu: not an x86-64 host, skipped" >&2
        exit 0
    fi
    zig build test -Doptimize=safe -Dcpu=baseline --summary all
    zig build test -Doptimize=safe -Dcpu=x86_64_v3 --summary all

[doc("Unit tests on a big-endian target, s390x, under qemu")]
[group("test")]
test-be: cache-guard
    zig build test -Dtarget=s390x-linux-musl -fqemu --summary all

[doc("Lint Zig, Go, Rust, Nix, Markdown, the workflows, and this justfile")]
[group("lint")]
lint:
    ziglint
    baskingspot-lint src
    zig fmt --check {{ zig_sources }}
    test -z "$(gofmt -l bench/go)"
    cargo fmt --check --manifest-path bench/rust/Cargo.toml
    nix fmt -- --ci
    oxfmt --check {{ markdown }}
    actionlint
    zizmor .
    just --fmt --check
    ! rg -n setRuntimeSafety src

[doc("Format everything lint checks")]
[group("lint")]
fmt:
    zig fmt {{ zig_sources }}
    gofmt -w bench/go
    cargo fmt --manifest-path bench/rust/Cargo.toml
    nix fmt
    oxfmt {{ markdown }}
    just --fmt

[doc("Fetch the conformance suites corpus/sources.tsv lists (NAMES, default all) and check the vendored ones")]
[group("corpus")]
corpus *NAMES:
    corpus/fetch {{ NAMES }}

[doc("Write the checksums of vendored directories DIRS (such as corpus/vendor/generated/tga; default every one with a .sha256 beside it)")]
[group("corpus")]
corpus-sums *DIRS:
    #!/usr/bin/env bash
    set -euo pipefail
    dirs=({{ DIRS }})
    [ ${#dirs[@]} -gt 0 ] || mapfile -t dirs < <(find corpus/vendor -name '*.sha256' | sed 's/\.sha256$//')
    for d in "${dirs[@]}"; do
        d=${d%/}
        (cd "$d" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | xargs -r sha256sum) > "$d.sha256"
    done

[doc("Run every fuzz target (or TARGETS) for SECONDS in all, or SECONDS each when written N/target (such as 60/target), ReleaseSafe; findings go to zig-out/fuzz/")]
[group("fuzz")]
fuzz SECONDS="600" SEED="" *TARGETS: cache-guard
    zig build fuzz -Doptimize=safe
    zig-out/bin/fuzz run {{ TARGETS }} \
        {{ if SECONDS =~ '/target$' { "--seconds-each " + trim_end_match(SECONDS, "/target") } else { "--seconds " + SECONDS } }} \
        {{ if SEED == "" { "" } else { "--seed " + SEED } }}

[doc("Run the fuzz targets on Zig's coverage-guided fuzzer for N inputs (such as 1M)")]
[group("fuzz")]
fuzz-zig N="1M": cache-guard
    #!/usr/bin/env bash
    set -euo pipefail
    # Zig 0.17 counts the build's failures before the fuzzer starts and keeps
    # that count for the exit code, so `zig build --fuzz=N` exits 0 after a
    # target error or a crash (baskingspot/testingx#9). Judge the test
    # runner's report instead: it prints one of the strings below only on a
    # finding.
    log=zig-out/fuzz/zig-build.log
    mkdir -p zig-out/fuzz
    status=0
    zig build fuzz-zig -Doptimize=safe --fuzz={{ N }} 2>&1 | tee "$log" || status=$?
    if grep -qF -e 'failed with error.' -e 'terminated with signal' -e 'input saved to' "$log"; then
        echo "fuzz-zig: the fuzzer reported a failure; its report is in $log" >&2
        exit 1
    fi
    exit "$status"

# 1K per target, not more: the 240s-per-target run already takes about 110 of
# the job's 180 minutes, and 100K per target never finished a nightly run.
[doc("The scheduled fuzz run (.github/workflows/fuzz.yml), not a push gate: the fetched suites, `just fuzz SECONDS` (N in all or N/target each), and 1K inputs per target on Zig's fuzzer")]
[group("fuzz")]
fuzz-scheduled SECONDS="240/target":
    just corpus qoi-test-images
    just fuzz {{ SECONDS }}
    just fuzz-zig 1K

[doc("Build the C oracle, zig-out/bin/image-oracle, linking what test/oracle/formats.def names")]
[group("oracle")]
oracle-build:
    #!/usr/bin/env bash
    set -euo pipefail
    # Each file compiles to an object named by the hash of its preprocessed
    # source and the compiler, in parallel, and only when that changes:
    # Wuffs's implementation (wuffs.c) alone takes 20 seconds. magick.c is
    # the oracle core's, so MagickWand is always linked.
    obj=zig-out/oracle-obj
    mkdir -p "$obj" zig-out/bin
    # shellcheck disable=SC2046
    flags=$(just _link MagickWand $(sed -n 's|.*// link: ||p' test/oracle/formats.def))
    cflags="-O2 -std=c11 -Wall"
    objects=()
    pids=()
    for c in test/oracle/*.c; do
        # shellcheck disable=SC2086
        key=$( { cc --version; echo "$cflags"; cc -E $cflags $flags "$c"; } | sha256sum | cut -c1-16)
        o="$obj/$(basename "$c" .c)-$key.o"
        objects+=("$o")
        if [ ! -f "$o" ]; then
            # shellcheck disable=SC2086
            (cc $cflags -c -o "$o.$$.tmp" "$c" $flags && mv -f "$o.$$.tmp" "$o") &
            pids+=($!)
        fi
    done
    for pid in "${pids[@]}"; do wait "$pid"; done
    # Linked beside it and renamed over it, so a running oracle keeps its
    # file and a concurrent build never sees half of one.
    # shellcheck disable=SC2086
    cc -o "zig-out/bin/image-oracle.$$.tmp" "${objects[@]}" $flags -lm
    mv -f "zig-out/bin/image-oracle.$$.tmp" zig-out/bin/image-oracle
    # The objects of earlier sources.
    find "$obj" -name '*.o' $(printf -- "-not -path %s " "${objects[@]}") -delete

# The compiler flags for a list of libraries: pkg-config packages, -l flags
# as they are, and `-` for none.
[private]
_link *LIBS:
    #!/usr/bin/env bash
    set -euo pipefail
    for lib in {{ LIBS }}; do
        case "$lib" in
            -) ;;
            -l*) printf '%s ' "$lib" ;;
            *) printf '%s ' "$(pkg-config --cflags --libs "$lib")" ;;
        esac
    done

[doc("Compare every decoder and encoder (or FORMATS, such as qoi qoi_encode) with its oracles on its corpus and N fuzzed inputs (default 100000); disagreements go to zig-out/oracle/")]
[group("oracle")]
oracle N="100000" SEED="1" *FORMATS: cache-guard
    #!/usr/bin/env bash
    set -euo pipefail
    # The C oracle builds while Zig builds the comparison.
    just oracle-build &
    zig build oracle -Doptimize=safe
    wait $!
    zig-out/bin/oracle-compare {{ N }} {{ SEED }} {{ FORMATS }}

[doc("CI's oracle run: the fetched suites and 20000 fuzzed inputs")]
[group("oracle")]
oracle-ci:
    just corpus qoi-test-images
    just oracle 20000 1

[doc("Fetch and generate the benchmark corpus in bench/corpus-gen/, and check it against the checksums in bench/corpus/")]
[group("bench")]
bench-corpus:
    bench/corpus/generate

[doc("Build every arm into zig-out/bin/bench-<arm>, for this machine's CPU")]
[group("bench")]
bench-build: cache-guard
    #!/usr/bin/env bash
    set -euo pipefail
    export NIX_ENFORCE_NO_NATIVE=0
    mkdir -p zig-out/bin
    zig build bench
    grep -v '^#' bench/c/arms.tsv | while IFS=$'\t' read -r arm pkgs; do
        # shellcheck disable=SC2046,SC2086
        cc -O3 -march=native -std=gnu11 -o "zig-out/bin/bench-$arm" bench/c/arm.c bench/c/"$arm"-*.c \
            $(just _link $pkgs) -lm
    done
    for arm in {{ rust_arms }}; do
        RUSTFLAGS="-C target-cpu=native" CARGO_TARGET_DIR="bench/rust/target/$arm" \
            cargo build --quiet --release --locked --features "$arm" --manifest-path bench/rust/Cargo.toml
        cc -O3 -march=native -std=gnu11 -DBENCH_EXTERNAL_INIT -o "zig-out/bin/bench-$arm" bench/c/arm.c \
            "bench/rust/target/$arm/release/libbench_rust.a" -lpthread -ldl -lm
    done
    GOAMD64=v3 go build -C bench/go -o ../../zig-out/bin/bench-go .

[doc("Compare with Wuffs, the reference libraries, Rust, and Go on this machine: checksums, peak RSS, then ROUNDS rounds on one core that time the arms on each row back to back, benchstat against this package, and a summary per operation. OPS picks operations from bench/ops.tsv (default all). The numbers are not claims")]
[group("bench")]
bench-compare ROUNDS="10" *OPS: bench-corpus bench-build
    #!/usr/bin/env bash
    set -euo pipefail
    out=zig-out/bench-compare
    rm -rf "$out" && mkdir -p "$out"
    arms=(image $(grep -v '^#' bench/c/arms.tsv | cut -f1) {{ rust_arms }} go)
    ops=({{ OPS }})
    export BENCHTIME_MS="${BENCHTIME_MS:-50}"
    # The outputs must match before the timings mean anything: every arm's
    # checksums against this package's, on the rows both have. An `own`
    # operation (bench/ops.tsv) may differ, and the differences are listed.
    # An arm skips the inputs it fails (`# SKIP <Row>/<input>`), which drop
    # out of its rows; this package must not fail any.
    for arm in "${arms[@]}"; do
        zig-out/bin/bench-$arm check "${ops[@]}" > "$out/check-$arm.txt" 2> "$out/stderr-$arm.txt" ||
            { cat "$out/stderr-$arm.txt"; exit 1; }
    done
    if grep '^# SKIP [^ ]*/' "$out/check-image.txt"; then
        echo "image failed the inputs above"
        exit 1
    fi
    {
        echo "cpu: $(lscpu | sed -n 's/^Model name: *//p'), $(nproc) threads"
        echo "image: ReleaseFast, native; C arms: cc -O3 -march=native; rust: target-cpu=native; go: GOAMD64=v3"
        echo "buffers: input ${BENCH_IN_OFFSET:-0} bytes past a page, output ${BENCH_OUT_OFFSET:-2048}; ${BENCHTIME_MS} ms a sample, {{ ROUNDS }} rounds"
    } | tee "$out/config.txt"
    status=0
    own=$(grep -v '^#' bench/ops.tsv | awk -F'\t' '$5 == "own" { print $2 }' | paste -sd'|')
    for arm in "${arms[@]:1}"; do
        join -t $'\t' <(grep -v '^#' "$out/check-image.txt" | sort) <(grep -v '^#' "$out/check-$arm.txt" | sort) |
            awk -F'\t' '$2 != $3' > "$out/check-diff-$arm.txt"
        if [ -s "$out/check-diff-$arm.txt" ]; then
            if grep -Ev "^(${own:-^})/" "$out/check-diff-$arm.txt" > "$out/check-fail-$arm.txt"; then
                echo "checksums differ between image and $arm (row, image, $arm):"
                cat "$out/check-fail-$arm.txt"
                status=1
            fi
        fi
        printf '%-9s %4d rows, %d differ on own operations, %d operations skipped, %d inputs failed and skipped\n' \
            "$arm" "$(grep -vc '^#' "$out/check-$arm.txt" || true)" "$(wc -l < "$out/check-diff-$arm.txt")" \
            "$(grep -c '^# SKIP Benchmark' "$out/check-$arm.txt" || true)" \
            "$(grep -c '^# SKIP [^ ]*/' "$out/check-$arm.txt" || true)"
        grep '^# SKIP [^ ]*/' "$out/check-$arm.txt" | sed 's/^# SKIP /          skipped /' || true
    done
    [ "$status" = 0 ] || exit 1
    # Peak RSS of one pass over each operation's inputs (`check`), then of
    # each size class's inputs on their own (`serve`, one timed call each;
    # the classes bench/summary.awk reports): the inputs and output buffers,
    # which every arm holds alike, plus the arm's runtime and any memory its
    # library allocates. A class row takes each arm's inputs it did not skip.
    class_inputs() {
        { grep "^$2/" "$out/check-$1.txt" || true; } | cut -f1 | sed "s|^$2/||" | awk -v c="$3" '{
            n = split($0, p, "-"); split(p[n], d, "x"); px = d[1] * (d[2] + 0)
            if ((px <= 4096 ? "icon" : px <= 1048576 ? "1mp" : "large") == c) print
        }'
    }
    echo
    {
        printf '%-26s' "peak RSS (MiB)"; printf '%9s' "${arms[@]}"; echo
        for op in ${ops[@]:-$(grep -v '^#' bench/ops.tsv | cut -f1)}; do
            printf '%-26s' "$op"
            for arm in "${arms[@]}"; do
                command time -f %M -o "$out/rss-run.txt" zig-out/bin/bench-$arm check "$op" > "$out/rss-check.txt" 2> /dev/null
                if grep -q '^# SKIP Benchmark' "$out/rss-check.txt"; then printf '%9s' -; continue; fi
                awk '{ printf "%9.1f", $1 / 1024 }' "$out/rss-run.txt"
            done
            echo
            row=$(awk -F'\t' -v op="$op" '$1 == op { print $2 }' bench/ops.tsv)
            for class in icon 1mp large; do
                [ -n "$(class_inputs image "$row" "$class")" ] || continue
                printf '%-26s' "  $class"
                for arm in "${arms[@]}"; do
                    inputs=$(class_inputs "$arm" "$row" "$class")
                    if [ -z "$inputs" ]; then printf '%9s' -; continue; fi
                    sed "s|^|$op |; s|\$| 1|" <<< "$inputs" |
                        command time -f %M -o "$out/rss-run.txt" zig-out/bin/bench-$arm serve > /dev/null 2>&1
                    awk '{ printf "%9.1f", $1 / 1024 }' "$out/rss-run.txt"
                done
                echo
            done
        done
    } | tee "$out/rss.txt"
    echo
    # The rounds. Each arm runs as a server (`bench-<arm> serve`) pinned to
    # the last core, and each row is timed by every arm that has it back to
    # back, in an order that rotates from row to row and round to round, so
    # the arms' samples of a row see the same machine. Every round starts
    # the servers afresh. Round 0 sizes each row's loop to BENCHTIME_MS and
    # is not counted; the rounds after it run that many iterations.
    core=$(( $(nproc) - 1 ))
    taskset -cp 0 $$ > /dev/null
    declare -A arg_of has iters to from
    while IFS=$'\t' read -r arg row _; do arg_of[$row]=$arg; done < <(grep -v '^#' bench/ops.tsv)
    mapfile -t rows < <(grep -v '^#' "$out/check-image.txt" | cut -f1)
    for arm in "${arms[@]}"; do
        while IFS=$'\t' read -r row _; do has[$arm/$row]=1; done < <(grep -v '^#' "$out/check-$arm.txt")
    done
    fifos=$(mktemp -d)
    trap 'rm -rf "$fifos"' EXIT
    start() {
        for arm in "${arms[@]}"; do
            mkfifo "$fifos/$arm.in" "$fifos/$arm.out"
            taskset -c "$core" zig-out/bin/bench-$arm serve < "$fifos/$arm.in" > "$fifos/$arm.out" 2>> "$out/stderr-$arm.txt" &
            exec {fd}> "$fifos/$arm.in"
            to[$arm]=$fd
            exec {fd}< "$fifos/$arm.out"
            from[$arm]=$fd
        done
    }
    stop() {
        for arm in "${arms[@]}"; do eval "exec ${to[$arm]}>&-"; done
        wait
        for arm in "${arms[@]}"; do eval "exec ${from[$arm]}<&-"; done
        rm -f "$fifos"/*
    }
    sample() {
        printf '%s %s %s\n' "$2" "$3" "$4" >&"${to[$1]}"
        if ! IFS= read -r line <&"${from[$1]}" || [[ $line != Benchmark* ]]; then
            echo "bench-$1 failed on $2 $3: $line"
            cat "$out/stderr-$1.txt"
            exit 1
        fi
    }
    for round in $(seq 0 {{ ROUNDS }}); do
        start
        j=0
        for row in "${rows[@]}"; do
            arg=${arg_of[${row%%/*}]}
            input=${row#*/}
            present=()
            for arm in "${arms[@]}"; do [ -n "${has[$arm/$row]:-}" ] && present+=("$arm"); done
            for i in "${!present[@]}"; do
                arm=${present[$(( (round + j + i) % ${#present[@]} ))]}
                if [ "$round" = 0 ]; then
                    sample "$arm" "$arg" "$input" 0
                    IFS=$'\t' read -r _ n _ <<< "$line"
                    iters[$arm/$row]=$n
                else
                    sample "$arm" "$arg" "$input" "${iters[$arm/$row]}"
                    echo "$line" >> "$out/raw-$arm.txt"
                fi
            done
            j=$(( j + 1 ))
        done
        stop
        echo "round $round of {{ ROUNDS }} done at $(date +%T)"
    done
    # Only the rows, and of each row only its throughput, for benchstat.
    files=()
    for arm in "${arms[@]}"; do
        [ -s "$out/raw-$arm.txt" ] || continue
        awk -F'\t' '/^Benchmark/ { print $1 "\t" $2 "\t" $4 }' "$out/raw-$arm.txt" > "$out/$arm.txt"
        files+=("$arm=$out/$arm.txt")
    done
    benchstat "${files[@]}" > "$out/benchstat.txt"
    echo "benchstat: $out/benchstat.txt"
    echo
    just bench-summary "$out" | tee "$out/summary.txt"

[doc("Summarize a bench-compare run in DIR: per operation and image size, this package's geomean throughput against each arm's, and each row's ratio with its interval into DIR/rows.txt")]
[group("bench")]
bench-summary DIR="zig-out/bench-compare":
    #!/usr/bin/env bash
    set -euo pipefail
    files=()
    for arm in image $(grep -v '^#' bench/c/arms.tsv | cut -f1) {{ rust_arms }} go; do
        [ -s "{{ DIR }}/$arm.txt" ] && files+=("{{ DIR }}/$arm.txt")
    done
    : > "{{ DIR }}/rows.txt"
    awk -v rows="{{ DIR }}/rows.txt" -f bench/summary.awk "${files[@]}"

[doc("Build the site into zig-out/site/image/: the guide (Zola, from docs/) and the API reference (docgen JSON, rendered by the theme's api.html) under api/. The router in baskingspot/site serves /image/... from it")]
[group("docs")]
doc: api
    baskingspot-docs build image

[doc("Edit the guide with live reload (http://127.0.0.1:1111), API reference included")]
[group("docs")]
guide: api
    baskingspot-docs serve image

# The API reference data. docgen comes from the baskingspot flake's docs shell,
# so this is not a Zig build dependency.
[private]
api:
    docgen --root src/root.zig --title image --repo-url https://github.com/baskingspot/image --rev main --format json --out docs/data

[doc("Deploy the rendered docs to Cloudflare as an assets-only Worker (config in wrangler.jsonc). Needs CLOUDFLARE_API_TOKEN in the environment, plus CLOUDFLARE_ACCOUNT_ID if the token can see more than one account")]
[group("docs")]
doc-deploy: doc
    wrangler deploy

[doc("Everything CI runs: the tests, the tests built for older x86-64 CPUs, the big-endian tests, lint, the oracle comparison, and the docs build")]
[group("ci")]
ci: test test-release test-cpu test-be lint oracle-ci doc
