#!/usr/bin/env bash
# =============================================================
# Bateria de testes — versões SEQUENCIAIS v4 (C, Java e Python)
#
# Mesma filosofia das baterias das versões paralelas
# (testes_radix_v3.sh e testes_radix_py.sh):
#   - oráculo independente: GNU sort
#   - testes negativos: cada caminho de erro deve terminar com o
#     código certo, mensagem clara e sem arquivo de saída
#   - nada é alterado no código testado
#
# Coloque na mesma pasta (ou aponte com as variáveis abaixo):
#   radix_sequencial_v4.c            (C — compilado pela bateria)
#   RadixSortSequencial.java         (Java — compilados pela bateria)
#   MainRadixSortSequencial.java
#   radix_sequencial_v41.py          (Python)
#   benchmark_radix_par_v5.sh        (opcional: habilita T8 para C e Python)
#   benchmark_java_v3.sh             (opcional: habilita T8 para Java)
#
# Uso:
#   ./testes_radix_seq.sh                       # as três linguagens
#   LINGUAGENS="c py" ./testes_radix_seq.sh     # só algumas
#   GRANDE=1 ARQ_GRANDES=~/Downloads/PUC_TCC_2/arquivos_teste ./testes_radix_seq.sh
#   PAR_C=./radix_paralelo_v3 PAR_JAVA_DIR=../RadixSortParalelo \
#     PAR_PY=./radix_paralelo_v3.py ./testes_radix_seq.sh   # habilita T10
#
# Variáveis:
#   FONTE_C       fonte C              (padrão: ./radix_sequencial_v4.c)
#   PROG_C        binário C já pronto  (padrão: compila FONTE_C com gcc -O2)
#   JAVA_DIR      pasta dos .java seq  (padrão: pasta da bateria)
#   JAVA_OPTS     opções da JVM        (padrão: -Xmx4g)
#   PROG_PY       script Python        (padrão: ./radix_sequencial_v41.py)
#   PAR_C / PAR_JAVA_DIR / PAR_PY      versões paralelas (só T10)
#   N_COMP        tamanho usado na T10 (padrão: 1000000; Python usa N_COMP/5)
#
# Grupos (para cada linguagem):
#   T0  compilação / sintaxe e execução básica
#   T1  corretude contra o GNU sort (8 distribuições x 8 tamanhos,
#       com e sem o argumento n_threads=1) e determinismo
#   T2  argumento n_threads: só 1 é aceito
#   T3  validação de argumentos
#   T4  validação do arquivo de entrada
#   T5  escrita da saída (pasta inexistente, disco cheio, FIFO)
#   T6  métricas (chaves, coerência, N_PASSADAS)
#   T7  (só C) AddressSanitizer + UndefinedBehaviorSanitizer
#   T8  compatibilidade com os benchmarks (THREADS="1")
#   T9  (GRANDE=1) entrada real de 10M
#   T10 (INFORMATIVO) comparação com a paralela com 1 thread
#
# Códigos esperados (mesma convenção das versões paralelas):
#   0 ok | 1 argumentos | 2 entrada | 3 recursos | 4 verificação | 5 escrita
# =============================================================
set -uo pipefail
export LC_ALL=C

AQUI="$(cd "$(dirname "$0")" && pwd)"
LINGUAGENS="${LINGUAGENS:-c java py}"
FONTE_C="${FONTE_C:-$AQUI/radix_sequencial_v4.c}"
PROG_C="${PROG_C:-}"
JAVA_DIR="${JAVA_DIR:-$AQUI}"
JAVA_OPTS="${JAVA_OPTS:--Xmx4g}"
PROG_PY="${PROG_PY:-$AQUI/radix_sequencial_v41.py}"
BENCH_V5="${BENCH_V5:-$AQUI/benchmark_radix_par_v5.sh}"
BENCH_JAVA="${BENCH_JAVA:-$AQUI/benchmark_java_v3.sh}"
GRANDE="${GRANDE:-0}"
ARQ_GRANDES="${ARQ_GRANDES:-$HOME/Downloads/PUC_TCC_2/arquivos_teste}"
PAR_C="${PAR_C:-}"; PAR_JAVA_DIR="${PAR_JAVA_DIR:-}"; PAR_PY="${PAR_PY:-}"
N_COMP="${N_COMP:-1000000}"
RELATORIO="$AQUI/relatorio_testes_seq_$(date +%Y%m%d_%H%M%S).txt"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0; SKIP=0; NPROC="$(nproc)"

log()   { echo "$*" | tee -a "$RELATORIO"; }
ok()    { PASS=$((PASS+1)); log "  [OK]    $1"; }
falha() { FAIL=$((FAIL+1)); log "  [FALHA] $1"; [ -n "${2:-}" ] && log "          $2"; }
pula()  { SKIP=$((SKIP+1)); log "  [PULA]  $1"; }
grupo() { log ""; log "== [$NOME] $1 =="; }
verifica() { local d=$1; shift; if "$@"; then ok "$d"; else falha "$d" "${DETALHE:-}"; fi; DETALHE=""; }
DETALHE=""
valor() { sed -n "s/^$1=//p" "$2" | head -1; }
mediana() { sort -g | awk '{v[NR]=$1} END {if (NR%2) print v[(NR+1)/2]; else print (v[NR/2]+v[NR/2+1])/2}'; }

# oráculo: GNU sort (no Ubuntu 26.04 o 'sort' padrão é o uutils)
if [ -z "${SORT_BIN:-}" ]; then
    SORT_BIN=sort
    for c in gnusort gsort sort; do
        command -v "$c" >/dev/null && "$c" --version 2>/dev/null | head -1 | grep -q GNU && { SORT_BIN=$c; break; }
    done
fi
SORT_OPTS=(); "$SORT_BIN" --version 2>/dev/null | head -1 | grep -q GNU && SORT_OPTS=(-S 25%)

gerar() {   # <dist> <n> <seed> <arquivo>
    awk -v n="$2" -v s="$3" -v d="$1" 'BEGIN {
        srand(s)
        split("0 1 9 10 99 100 999999999 1000000000 2147483646 2147483647", L, " ")
        for (i = 0; i < n; i++) {
            if      (d == "unif9")   v = 1 + int(rand() * 999999999)
            else if (d == "intmax")  v = (i == 0) ? 2147483647 : int(rand() * 2147483647)
            else if (d == "iguais")  v = 424242
            else if (d == "zeros")   v = 0
            else if (d == "cresc")   v = i
            else if (d == "decresc") v = n - i
            else if (d == "poucos")  v = int(rand() * 10)
            else if (d == "limites") v = L[1 + int(rand() * 10)]
            printf "%d\n", v
        }
    }' > "$4"
}
confere() { head -n "$3" "$1" | "$SORT_BIN" -n | cmp -s - "$2"; }

# sem "Traceback" (Python) nem pilha de exceção (Java) no stderr
sem_pilha() { ! grep -qE "Traceback \(most recent call last\)|Exception in thread|^[[:space:]]+at [A-Za-z_.$]+\(" "$T/err"; }

# P = comando da linguagem atual (definido em preparar_<ling>)
P=()
executa() { "${P[@]}" "$@" 2> "$T/err"; RC=$?; }

log "Bateria de testes — versões sequenciais v4 — $(date -Iseconds)"
log "Máquina: $(uname -srm), $NPROC CPUs lógicas"
log "Oráculo (sort): $SORT_BIN — $("$SORT_BIN" --version 2>/dev/null | head -1)"
log "Linguagens: $LINGUAGENS"
HERDADAS=""
for v in DIR_ENTRADAS DIR_REF BASE_DIR PROGRAMA SRC_DIR GEN_DIR MAIN_CLASS THREADS TAMANHOS REPETICOES; do
    [ -n "${!v:-}" ] && HERDADAS="$HERDADAS $v"
done
[ -n "$HERDADAS" ] && log "AVISO: variáveis de benchmark exportadas neste terminal:$HERDADAS (a bateria as ignora; para os benchmarks, prefira um terminal novo)"

# =============================================================
# Preparação de cada linguagem (= T0 compilação). Retorna 1 se
# os fontes não existem (a linguagem é pulada).
# =============================================================
preparar_c() {
    NOME="C"; ROTULO_V5="radix_sequencial_v4"; VERSAO_ESP="v4-seq"; KEYS_EXTRA=""
    grupo "T0 — Compilação"
    if [ -n "$PROG_C" ]; then
        [ -x "$PROG_C" ] || { falha "PROG_C='$PROG_C' não é executável"; return 1; }
        BIN_C="$PROG_C"; log "  [INFO]  usando binário pronto: $BIN_C"
    else
        [ -f "$FONTE_C" ] || { pula "$FONTE_C não encontrado — C pulado"; return 1; }
        command -v gcc >/dev/null || { pula "gcc não encontrado — C pulado"; return 1; }
        BIN_C="$T/radix_sequencial_v4"
        gcc -O2 -std=c11 -Wall -Wextra "$FONTE_C" -o "$BIN_C" 2> "$T/gcc.txt"; rc=$?
        DETALHE="$(head -3 "$T/gcc.txt" | tr '\n' ' ')"
        verifica "gcc -O2 -std=c11 -Wall -Wextra compila" [ $rc -eq 0 ]
        [ $rc -eq 0 ] || return 1
        DETALHE="$(grep -m2 warning "$T/gcc.txt" | tr '\n' ' ')"
        verifica "nenhum aviso de compilação" [ ! -s "$T/gcc.txt" ]
        log "  [INFO]  $(gcc --version | head -1)"
    fi
    P=("$BIN_C")
}

preparar_java() {
    NOME="Java"; VERSAO_ESP="v4-java-seq"; KEYS_EXTRA="TEMPO_PREPARO_S AQUECIMENTO"
    grupo "T0 — Compilação"
    if [ ! -f "$JAVA_DIR/MainRadixSortSequencial.java" ] || [ ! -f "$JAVA_DIR/RadixSortSequencial.java" ]; then
        pula "MainRadixSortSequencial.java / RadixSortSequencial.java não encontrados em $JAVA_DIR — Java pulado"; return 1
    fi
    command -v javac >/dev/null && command -v java >/dev/null || { pula "java/javac não encontrados — Java pulado"; return 1; }
    CLS="$T/cls_java"; mkdir -p "$CLS"
    javac -Xlint:all -d "$CLS" "$JAVA_DIR/MainRadixSortSequencial.java" "$JAVA_DIR/RadixSortSequencial.java" 2>&1 | grep -v '^Picked up' > "$T/javac.txt"; rc=${PIPESTATUS[0]}
    DETALHE="$(head -3 "$T/javac.txt" | tr '\n' ' ')"
    verifica "javac -Xlint:all compila" [ $rc -eq 0 ]
    [ $rc -eq 0 ] || return 1
    DETALHE="$(head -2 "$T/javac.txt" | tr '\n' ' ')"
    verifica "nenhum aviso do javac" [ ! -s "$T/javac.txt" ]
    log "  [INFO]  $(java -version 2>&1 | grep -v '^Picked up' | head -1)"
    # shellcheck disable=SC2206
    P=(java $JAVA_OPTS -cp "$CLS" MainRadixSortSequencial)
}

preparar_py() {
    NOME="Python"; VERSAO_ESP="v4.1-py-seq"; KEYS_EXTRA="TEMPO_PREPARO_S"
    grupo "T0 — Sintaxe"
    [ -f "$PROG_PY" ] || { pula "$PROG_PY não encontrado — Python pulado"; return 1; }
    command -v python3 >/dev/null || { pula "python3 não encontrado — Python pulado"; return 1; }
    verifica "compila sem erro de sintaxe (py_compile)" python3 -m py_compile "$PROG_PY"
    log "  [INFO]  $(python3 -V 2>&1)"
    log "  [INFO]  programa: $PROG_PY"
    P=(python3 "$PROG_PY")
}

# =============================================================
# Testes comuns às três linguagens
# =============================================================
testes_comuns() {
    gerar unif9 1000 1 "$T/in.txt"
    rm -f "$T/out.txt"
    executa "$T/in.txt" "$T/out.txt" 1000
    DETALHE="rc=$RC: $(head -2 "$T/err" | tr '\n' ' ')"
    verifica "execução básica (1000 números) termina com código 0" [ "$RC" -eq 0 ]
    verifica "imprime VERIFICACAO=OK" [ "$(valor VERIFICACAO "$T/err")" = "OK" ]
    verifica "VERSAO=$VERSAO_ESP" [ "$(valor VERSAO "$T/err")" = "$VERSAO_ESP" ]
    confere "$T/in.txt" "$T/out.txt" 1000; verifica "saída idêntica ao sort -n" [ $? -eq 0 ]

    # ---------------------------------------------------------
    grupo "T1 — Corretude contra GNU sort"
    local total=0 erros=0 primeiro="" d n arg
    for d in unif9 intmax iguais zeros cresc decresc poucos limites; do
        for n in 1 2 3 7 10 100 1000 20000; do
            gerar "$d" "$n" "$n" "$T/in.txt"
            "$SORT_BIN" -n "$T/in.txt" > "$T/ref.txt"
            for arg in "" 1; do
                total=$((total+1)); rm -f "$T/out.txt"
                # shellcheck disable=SC2086
                "${P[@]}" "$T/in.txt" "$T/out.txt" "$n" $arg 2> "$T/err"; rc=$?
                if [ $rc -ne 0 ] || ! cmp -s "$T/ref.txt" "$T/out.txt"; then
                    erros=$((erros+1)); [ -z "$primeiro" ] && primeiro="dist=$d n=$n arg='$arg' rc=$rc"
                fi
            done
        done
    done
    DETALHE="$erros erro(s); primeiro: $primeiro"
    verifica "$total execuções (8 distribuições x 8 tamanhos x com/sem n_threads=1) idênticas ao sort -n" [ "$erros" -eq 0 ]

    gerar unif9 20000 3 "$T/in.txt"
    "${P[@]}" "$T/in.txt" "$T/o1.txt" 20000 2>/dev/null
    local iguais=1 k
    for k in 1 2; do
        "${P[@]}" "$T/in.txt" "$T/o2.txt" 20000 1 2>/dev/null
        cmp -s "$T/o1.txt" "$T/o2.txt" || iguais=0
    done
    verifica "determinismo: 3 execuções com saídas idênticas" [ $iguais -eq 1 ]

    # ---------------------------------------------------------
    grupo "T2 — Argumento n_threads"
    gerar unif9 500 11 "$T/in.txt"
    executa "$T/in.txt" "$T/out.txt" 500 1
    verifica "n_threads=1 aceito e N_THREADS=1 informado" \
        bash -c "[ $RC -eq 0 ] && [ \"\$(sed -n 's/^N_THREADS=//p' '$T/err')\" = 1 ]"
    executa "$T/in.txt" "$T/out.txt" 500
    verifica "sem n_threads: N_THREADS=1 informado" [ "$(valor N_THREADS "$T/err")" = "1" ]
    for th in 2 4 32 0 abc; do
        rm -f "$T/out.txt"
        executa "$T/in.txt" "$T/out.txt" 500 "$th"
        DETALHE="rc=$RC: $(tail -1 "$T/err")"
        verifica "n_threads=$th -> código 1, sem saída e sem pilha de erro" \
            bash -c "[ $RC -eq 1 ] && [ ! -e '$T/out.txt' ] && ! grep -qE 'Traceback|Exception in thread' '$T/err'"
    done

    # ---------------------------------------------------------
    grupo "T3 — Argumentos"
    gerar unif9 100 1 "$T/in.txt"
    local casos=(
      "sem argumentos|"
      "só 2 argumentos|$T/in.txt $T/out.txt"
      "quantidade '1e6'|$T/in.txt $T/out.txt 1e6"
      "quantidade 'abc'|$T/in.txt $T/out.txt abc"
      "quantidade '0'|$T/in.txt $T/out.txt 0"
      "quantidade '-5'|$T/in.txt $T/out.txt -5"
      "quantidade '99999999999999999999'|$T/in.txt $T/out.txt 99999999999999999999"
      "argumentos demais|$T/in.txt $T/out.txt 100 1 extra"
    )
    local c desc args
    for c in "${casos[@]}"; do
        desc="${c%%|*}"; args="${c#*|}"
        rm -f "$T/out.txt"
        # shellcheck disable=SC2086
        "${P[@]}" $args 2> "$T/err"; RC=$?
        DETALHE="rc=$RC: $(tail -1 "$T/err")"
        verifica "$desc -> código 1, sem saída e sem pilha de erro" \
            bash -c "[ $RC -eq 1 ] && [ ! -e '$T/out.txt' ]"
        sem_pilha || falha "$desc -> pilha de erro no stderr" "$(head -1 "$T/err")"
    done

    # ---------------------------------------------------------
    grupo "T4 — Arquivo de entrada"
    entrada_erro() {   # <descrição> <conteúdo> <quantidade> <código esperado>
        printf "$2" > "$T/e.txt"; rm -f "$T/out.txt"
        executa "$T/e.txt" "$T/out.txt" "$3"
        DETALHE="rc=$RC (esperado $4): $(tail -1 "$T/err")"
        verifica "$1 -> código $4 e sem arquivo de saída" bash -c "[ $RC -eq $4 ] && [ ! -e '$T/out.txt' ]"
        sem_pilha || falha "$1 -> pilha de erro no stderr" "$(head -1 "$T/err")"
    }
    rm -f "$T/out.txt"
    executa "$T/nao_existe.txt" "$T/out.txt" 10
    DETALHE="rc=$RC: $(tail -1 "$T/err")"
    verifica "arquivo inexistente -> código 2 e sem arquivo de saída" bash -c "[ $RC -eq 2 ] && [ ! -e '$T/out.txt' ]"
    entrada_erro "arquivo vazio"               ""                   1 2
    entrada_erro "menos números que o pedido"  "5\n3\n1\n"         10 2
    entrada_erro "separado por vírgulas"       "10,3,7\n"           3 2
    entrada_erro "linha de cabeçalho"          "# numeros\n10\n3\n" 2 2
    entrada_erro "número negativo"             "5\n-3\n10\n"        3 2
    entrada_erro "valor > INT_MAX"             "1\n2147483648\n"    2 2
    entrada_erro "número com sinal '+'"        "1\n+2\n"            2 2
    entrada_erro "número decimal"              "1\n2.5\n"           2 2

    printf "30\r\n10\r\n20\r\n" > "$T/e.txt"
    executa "$T/e.txt" "$T/out.txt" 3
    verifica "finais de linha CRLF aceitos" bash -c "[ $RC -eq 0 ] && [ \"\$(tr '\n' ' ' < '$T/out.txt')\" = '10 20 30 ' ]"
    printf "30 10\t20\n\n  5" > "$T/e.txt"
    executa "$T/e.txt" "$T/out.txt" 4
    verifica "espaços, tabs, linhas vazias e sem \\n final aceitos" bash -c "[ $RC -eq 0 ] && [ \"\$(tr '\n' ' ' < '$T/out.txt')\" = '5 10 20 30 ' ]"
    printf "2147483647\n0\n2147483646\n" > "$T/e.txt"
    executa "$T/e.txt" "$T/out.txt" 3
    verifica "0 e INT_MAX aceitos e ordenados" bash -c "[ $RC -eq 0 ] && [ \"\$(tr '\n' ' ' < '$T/out.txt')\" = '0 2147483646 2147483647 ' ]"
    gerar unif9 1000 5 "$T/in.txt"
    executa "$T/in.txt" "$T/out.txt" 600
    verifica "arquivo com mais números: lê os 600 primeiros e ordena" \
        bash -c "[ $RC -eq 0 ] && [ \$(wc -l < '$T/out.txt') -eq 600 ]"
    confere "$T/in.txt" "$T/out.txt" 600; verifica "prefixo de 600: idêntico ao sort -n" [ $? -eq 0 ]

    # ---------------------------------------------------------
    grupo "T5 — Escrita da saída"
    gerar unif9 20000 9 "$T/in.txt"
    executa "$T/in.txt" "$T/sem_pasta/out.txt" 20000
    DETALHE="rc=$RC: $(tail -1 "$T/err")"
    verifica "pasta de saída inexistente -> código 5" [ "$RC" -eq 5 ]
    sem_pilha || falha "pasta inexistente -> pilha de erro no stderr" "$(head -1 "$T/err")"

    # disco cheio: limite de 300 KB < saída de 50 000 números (~490 KB)
    gerar unif9 50000 9 "$T/in50k.txt"
    echo "ANTIGO" > "$T/out.txt"; rm -f "$T/out.txt.tmp"
    ( ulimit -f 300; trap '' XFSZ; exec "${P[@]}" "$T/in50k.txt" "$T/out.txt" 50000 ) 2> "$T/err"; RC=$?
    DETALHE="rc=$RC: $(tail -1 "$T/err")"
    verifica "disco cheio (ulimit -f) -> código 5" [ "$RC" -eq 5 ]
    verifica "disco cheio: arquivo anterior preservado" [ "$(cat "$T/out.txt")" = "ANTIGO" ]
    verifica "disco cheio: nenhum .tmp deixado para trás" [ ! -e "$T/out.txt.tmp" ]

    # destino que não é arquivo regular (FIFO): escreve nele, sem apagá-lo
    rm -f "$T/saida_fifo"; mkfifo "$T/saida_fifo"
    cat "$T/saida_fifo" > "$T/fifo_out.txt" & local leitor=$!
    executa "$T/in.txt" "$T/saida_fifo" 20000
    wait $leitor 2>/dev/null
    verifica "destino FIFO: preservado e recebe a saída correta" \
        bash -c "[ $RC -eq 0 ] && [ -p '$T/saida_fifo' ] && cmp -s <('$SORT_BIN' -n '$T/in.txt') '$T/fifo_out.txt'"
    rm -f "$T/saida_fifo"

    executa "$T/in.txt" "$T/out.txt" 20000
    verifica "sobrescreve saída existente: 20000 linhas e sem .tmp" \
        bash -c "[ $RC -eq 0 ] && [ \$(wc -l < '$T/out.txt') -eq 20000 ] && [ ! -e '$T/out.txt.tmp' ]"

    # ---------------------------------------------------------
    grupo "T6 — Métricas"
    gerar unif9 20000 13 "$T/in.txt"
    executa "$T/in.txt" "$T/out.txt" 20000 1
    local faltando="" kk
    for kk in VERSAO N_THREADS N_PASSADAS TEMPO_LEITURA_S TEMPO_SORT_S TEMPO_VERIFICACAO_S TEMPO_ESCRITA_S TEMPO_DECORRIDO_S VERIFICACAO $KEYS_EXTRA; do
        [ -n "$(valor $kk "$T/err")" ] || faltando="$faltando $kk"
    done
    DETALHE="faltando:$faltando"
    verifica "todas as métricas CHAVE=valor presentes ($( [ -n "$KEYS_EXTRA" ] && echo "inclui $KEYS_EXTRA" || echo "formato v5"))" [ -z "$faltando" ]
    local coerente
    coerente=$(awk -v l="$(valor TEMPO_LEITURA_S "$T/err")" -v s="$(valor TEMPO_SORT_S "$T/err")" \
                   -v v="$(valor TEMPO_VERIFICACAO_S "$T/err")" -v e="$(valor TEMPO_ESCRITA_S "$T/err")" \
                   -v d="$(valor TEMPO_DECORRIDO_S "$T/err")" \
                   'BEGIN { print (l > 0 && s > 0 && v >= 0 && e > 0 && l+s+v+e <= d*1.001) ? 1 : 0 }')
    DETALHE="$(grep '^TEMPO_' "$T/err" | tr '\n' ' ')"
    verifica "tempos positivos e leitura+sort+verificação+escrita <= decorrido" [ "$coerente" = 1 ]
    local passadas_ok=1 par
    DETALHE=""
    for par in "unif9 9" "intmax 10" "poucos 1" "zeros 0"; do
        set -- $par
        gerar "$1" 500 1 "$T/p.txt"
        "${P[@]}" "$T/p.txt" "$T/out.txt" 500 2> "$T/err"
        [ "$(valor N_PASSADAS "$T/err")" = "$2" ] || { passadas_ok=0; DETALHE="$DETALHE $1: esperado $2, obtido $(valor N_PASSADAS "$T/err");"; }
    done
    verifica "N_PASSADAS = nº de dígitos do máximo (9, 10, 1 e 0 para só zeros)" [ $passadas_ok -eq 1 ]
}

# =============================================================
# T7 — Sanitizadores (só C)
# =============================================================
testes_sanitizer_c() {
    grupo "T7 — AddressSanitizer + UBSan"
    [ -n "$PROG_C" ] && [ ! -f "$FONTE_C" ] && { pula "fonte C ausente"; return; }
    if ! gcc -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -std=c11 "$FONTE_C" -o "$T/seq_asan" 2>/dev/null; then
        pula "gcc sem suporte a -fsanitize"; return
    fi
    local erros=0 d n
    for d in unif9 intmax zeros limites; do
        for n in 1 7 1000 20000; do
            gerar "$d" "$n" "$n" "$T/in.txt"
            ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=halt_on_error=1 \
                "$T/seq_asan" "$T/in.txt" "$T/out.txt" "$n" 2> "$T/err" || erros=$((erros+1))
            grep -qE "ERROR: (Address|Leak)Sanitizer|runtime error" "$T/err" && erros=$((erros+1))
        done
    done
    for c in "" "5\n-3\n" "1\n2147483648\n"; do
        printf "$c" > "$T/e.txt"
        "$T/seq_asan" "$T/e.txt" "$T/out.txt" 2 2> "$T/err"
        grep -qE "ERROR: (Address|Leak)Sanitizer|runtime error" "$T/err" && erros=$((erros+1))
    done
    DETALHE="$(grep -m1 -E 'Sanitizer|runtime error' "$T/err")"
    verifica "16 execuções válidas + 3 caminhos de erro sem erro de memória, vazamento ou UB" [ $erros -eq 0 ]
}

# =============================================================
# T8 — Compatibilidade com os benchmarks
# =============================================================
confere_csv() {   # <csv> <linhas esperadas> <versao esperada>
    local csv=$1 linhas
    linhas=$(tail -n +2 "$csv" | wc -l)
    DETALHE="CSV com $linhas linha(s); $(grep -m1 -E 'AVISO|pulando' "$T/bench.out")"
    verifica "CSV com $2 linhas de dados" [ "$linhas" -eq "$2" ]
    [ "$linhas" -gt 0 ] || return   # sem dados, as conferências abaixo passariam à toa
    local vazios
    vazios=$(tail -n +2 "$csv" | awk -F, '{for(i=1;i<=24;i++) if($i=="") c++} END{print c+0}')
    DETALHE="$vazios campos vazios"
    verifica "nenhum campo vazio nas colunas 1–24" [ "$vazios" -eq 0 ]
    verifica "coluna versao = $3 e n_threads_reais = 1" \
        bash -c "tail -n +2 '$csv' | awk -F, '\$2 != \"$3\" || \$8 != 1 { bad=1 } END { exit bad }'"
}

testes_bench_v5() {   # <programa a copiar> <nome no bench>
    grupo "T8 — Benchmark v5 (THREADS=\"1\")"
    [ -f "$BENCH_V5" ] || { pula "benchmark_radix_par_v5.sh não encontrado"; return; }
    [ -x /usr/bin/time ] || { pula "/usr/bin/time ausente (sudo apt install time)"; return; }
    local B="$T/bench_$2"; mkdir -p "$B/arquivos_teste"
    cp "$1" "$B/$2"; chmod +x "$B/$2"
    gerar unif9 100000 42 "$B/arquivos_teste/radix_geral_100k.txt"
    # caminhos explícitos: variáveis exportadas no terminal (ex.: DIR_ENTRADAS de
    # outra rodada) não podem desviar o benchmark da entrada gerada aqui
    BASE_DIR="$B" PROGRAMA="./$2" DIR_ENTRADAS="$B/arquivos_teste" DIR_REF="$B/referencias" \
        TAMANHOS="100000" THREADS="1" REPETICOES=3 EMBARALHAR=1 \
        AQUECIMENTO=1 ENERGIA=0 SORT_BIN="$SORT_BIN" bash "$BENCH_V5" > "$T/bench.out" 2>&1; RC=$?
    local csv; csv=$(ls "$B"/metricas_radix_par_v5_*.csv 2>/dev/null | head -1)
    DETALHE="rc=$RC; $(grep -m1 -E 'ERRO|pulando' "$T/bench.out")"
    verifica "benchmark v5 roda a versão sequencial e valida todas as execuções (cmp com a referência)" \
        bash -c "[ $RC -eq 0 ] && ! grep -q pulando '$T/bench.out'"
    if [ -n "$csv" ]; then confere_csv "$csv" 3 "$VERSAO_ESP"; else falha "CSV do benchmark não foi criado"; fi
}

testes_bench_java() {
    grupo "T8 — Benchmark Java v3 (THREADS=\"1\", JIT frio e aquecido)"
    [ -f "$BENCH_JAVA" ] || { pula "benchmark_java_v3.sh não encontrado"; return; }
    [ -x /usr/bin/time ] || { pula "/usr/bin/time ausente (sudo apt install time)"; return; }
    local B="$T/bench_java"; mkdir -p "$B/arquivos_teste"
    cp "$BENCH_JAVA" "$B/bench.sh"
    gerar unif9 100000 42 "$B/arquivos_teste/radix_geral_100k.txt"
    local aq csv
    for aq in 0 1; do
        rm -f "$B"/metricas_radix_java_v3_*.csv
        env -u MAIN_CLASS -u PIN \
            SRC_DIR="$JAVA_DIR" GEN_DIR="$B" DIR_ENTRADAS="$B/arquivos_teste" DIR_REF="$B/referencias" \
            TAMANHOS="100000" THREADS="1" REPETICOES=3 EMBARALHAR=1 AQUECIMENTO=1 ENERGIA=0 AQUECER_JIT=$aq \
            JAVA_OPTS="-Xms1g -Xmx1g" SORT_BIN="$SORT_BIN" bash "$B/bench.sh" > "$T/bench.out" 2>&1; RC=$?
        csv=$(ls "$B"/metricas_radix_java_v3_*.csv 2>/dev/null | head -1)
        DETALHE="rc=$RC; $(grep -m1 ERRO "$T/bench.out")"
        verifica "AQUECER_JIT=$aq: benchmark detecta MainRadixSortSequencial e valida as execuções" \
            bash -c "[ $RC -eq 0 ] && grep -q 'main: MainRadixSortSequencial' '$T/bench.out'"
        if [ -n "$csv" ]; then
            confere_csv "$csv" 3 "$VERSAO_ESP"
            verifica "AQUECER_JIT=$aq: colunas aquecimento_jit=$aq e tempo_preparo_s preenchidas" \
                bash -c "tail -n +2 '$csv' | awk -F, '\$26 != $aq || \$28 == \"\" { bad=1 } END { exit bad }'"
        else
            falha "CSV do benchmark Java não foi criado"
        fi
    done
}

# =============================================================
# T9 — Entrada real de 10M (GRANDE=1)
# =============================================================
testes_grande() {
    [ "$GRANDE" = "1" ] || return
    grupo "T9 — Entrada real de 10M"
    local f="$ARQ_GRANDES/radix_geral_10M.txt"
    [ -f "$f" ] || { pula "$f não encontrado"; return; }
    if [ ! -s "$T/ref_g.txt" ]; then
        "$SORT_BIN" -n "${SORT_OPTS[@]}" "$f" > "$T/ref_g.txt"
    fi
    local n; n=$(wc -l < "$f")
    executa "$f" "$T/out_g.txt" "$n" 1
    DETALHE="rc=$RC; $(tail -1 "$T/err")"
    verifica "10M: idêntico ao sort -n (sort=$(valor TEMPO_SORT_S "$T/err")s)" \
        bash -c "[ $RC -eq 0 ] && cmp -s '$T/ref_g.txt' '$T/out_g.txt'"
    rm -f "$T/out_g.txt"
}

# =============================================================
# T10 — Comparação com a paralela com 1 thread (INFORMATIVO)
# =============================================================
comparar() {   # <n> <reps> <cmd paralelo...>  (P = sequencial)
    local n=$1 reps=$2; shift 2
    gerar unif9 "$n" 77 "$T/cmp.txt"
    local i s_seq="" s_par=""
    for ((i = 1; i <= reps; i++)); do      # alterna seq/par para dividir o ruído
        "${P[@]}" "$T/cmp.txt" "$T/o_seq.txt" "$n" 1 2> "$T/err";  s_seq="$s_seq $(valor TEMPO_SORT_S "$T/err")"
        "$@"      "$T/cmp.txt" "$T/o_par.txt" "$n" 1 2> "$T/err";  s_par="$s_par $(valor TEMPO_SORT_S "$T/err")"
    done
    cmp -s "$T/o_seq.txt" "$T/o_par.txt" || falha "T10: saídas seq e par diferem"
    local ms mp
    ms=$(tr ' ' '\n' <<< "$s_seq" | grep . | mediana); mp=$(tr ' ' '\n' <<< "$s_par" | grep . | mediana)
    log "  [INFO]  n=$n, $reps reps, mediana TEMPO_SORT_S: seq=${ms}s  par(1 thread)=${mp}s  par/seq=$(awk -v a="$mp" -v b="$ms" 'BEGIN{printf "%.3f", a/b}')"
}

testes_comparacao() {
    grupo "T10 — Comparação com a paralela com 1 thread (INFORMATIVO, não reprova)"
    case "$LING" in
      c)    [ -n "$PAR_C" ] && [ -x "$PAR_C" ] || { pula "defina PAR_C=<binário paralelo>"; return; }
            comparar "$N_COMP" 7 "$PAR_C" ;;
      java) [ -n "$PAR_JAVA_DIR" ] && [ -d "$PAR_JAVA_DIR" ] || { pula "defina PAR_JAVA_DIR=<pasta dos .java paralelos>"; return; }
            mkdir -p "$T/cls_par"
            javac -d "$T/cls_par" "$PAR_JAVA_DIR"/*.java 2>/dev/null || { pula "falha ao compilar a paralela Java"; return; }
            local mainp; mainp=$(basename "$(grep -l 'public static void main' "$PAR_JAVA_DIR"/*.java | head -1)" .java)
            # shellcheck disable=SC2086
            comparar "$N_COMP" 7 java $JAVA_OPTS -cp "$T/cls_par" "$mainp" ;;
      py)   [ -n "$PAR_PY" ] && [ -f "$PAR_PY" ] || { pula "defina PAR_PY=<script paralelo>"; return; }
            comparar $((N_COMP / 5)) 5 python3 "$PAR_PY" ;;
    esac
}

# =============================================================
for LING in $LINGUAGENS; do
    case "$LING" in
      c)    preparar_c    || continue ;;
      java) preparar_java || continue ;;
      py)   preparar_py   || continue ;;
      *)    log "linguagem desconhecida: $LING (use c, java, py)"; continue ;;
    esac
    testes_comuns
    case "$LING" in
      c)    testes_sanitizer_c; testes_bench_v5 "$BIN_C" radix_sequencial_v4 ;;
      java) testes_bench_java ;;
      py)   testes_bench_v5 "$PROG_PY" radix_sequencial_v41.py ;;
    esac
    testes_grande
    testes_comparacao
done

# =============================================================
log ""
log "================================================"
log "RESULTADO: $PASS OK, $FAIL FALHA(S), $SKIP PULADO(S)"
log "Relatório: $RELATORIO"
log "================================================"
[ $FAIL -eq 0 ]
