# Resultados das medições

Cada pasta é uma rodada completa, com os três arquivos gerados pelo script de medição, nos nomes originais:

| Arquivo | Conteúdo |
|---|---|
| `metricas_*.csv` | uma linha por execução medida: tempos por fase (leitura, ordenação, verificação, escrita), tempo total, CPU, memória e trocas de contexto |
| `energia_*.csv` | rodada separada, com `perf stat` sobre os contadores RAPL (domínios PKG e CORE) |
| `ambiente_*.txt` | máquina, versões, opções da rodada e o **sha256 do programa medido** |

Todas as rodadas foram feitas na mesma máquina (AMD Ryzen 9 9950X3D, Ubuntu 26.04, GCC 15.2.0, OpenJDK 25.0.4.1, CPython 3.14.4), com 10 repetições medidas e 1 execução de aquecimento descartada por configuração, ordem das threads embaralhada e saída de todas as execuções comparada com o GNU sort.

Os valores da monografia são a **mediana** de `tempo_sort_s` por tamanho e número de threads. No Java, a monografia soma `tempo_sort_s + tempo_preparo_s` (alocação do vetor auxiliar, que no C fica dentro do intervalo medido).

## Rodadas da monografia

### Versões paralelas (`paralelo/`)

| Pasta | Programa (sha256, início) | Opções | Data | Usada em |
|---|---|---|---|---|
| `c_20261001_160306` | `radix_paralelo_v3` (`829ccb61…`), versão `v3` | `OMP_PROC_BIND=close OMP_PLACES=cores`, threads 1–32 | 01/10/2026 | Tabelas 4, 8, 9, 10 e 11; Figuras 6 a 9 |
| `java_jit_frio_20261015_124618` | fontes Java paralelas (`765bae08…`), versão `v4-java` | `JAVA_OPTS=-Xms4g -Xmx4g`, `AQUECER_JIT=0`, `PIN=0` | 15/10/2026 | Tabelas 4, 9, 10 e 11; Figuras 6 a 9 |
| `java_jit_aquecido_20261015_132432` | fontes Java paralelas (`765bae08…`), versão `v4-java` | `JAVA_OPTS=-Xms4g -Xmx4g -Dradix.aquecimento=1`, `AQUECER_JIT=1` | 15/10/2026 | Tabela 9; Figuras 6 e 7; subseção 5.3.1 |
| `python_20261014_105302` | `radix_paralelo_v3.py` (`4e8fc97e…`), versão `v3_py` | processos 1–32 | 14/10/2026 | Tabelas 4, 9, 10 e 11; Figuras 6 a 9 |

### Versões sequenciais (`sequencial/`)

| Pasta | Programa (sha256, início) | Opções | Data | Usada em |
|---|---|---|---|---|
| `c_O0_20261109_210322` | `radix_seq_O0` (`0f2d2a0c…`), versão `v4-seq` | `gcc -O0` | 09/11/2026 | Tabela 5 |
| `c_O2_20261109_210807` | `radix_seq_O2` (`3e5d4caa…`), versão `v4-seq` | `gcc -O2` | 09/11/2026 | Tabelas 4, 5 e 11 |
| `c_O3_20261109_211107` | `radix_seq_O3` (`60dd0cc8…`), versão `v4-seq` | `gcc -O3` | 09/11/2026 | Tabela 5 |
| `java_xint_20261109_212642` | fontes Java sequenciais (`2e181a5d…`), versão `v4-java-seq` | `JAVA_OPTS=-Xms4g -Xmx4g -Xint` | 09/11/2026 | Tabela 6 |
| `java_jit_frio_20261109_220135` | fontes Java sequenciais (`2e181a5d…`), versão `v4-java-seq` | `JAVA_OPTS=-Xms4g -Xmx4g`, `AQUECER_JIT=0` | 09/11/2026 | Tabelas 4, 6 e 11 |
| `java_jit_aquecido_20261109_220442` | fontes Java sequenciais (`2e181a5d…`), versão `v4-java-seq` | `JAVA_OPTS=-Xms4g -Xmx4g -Dradix.aquecimento=1`, `AQUECER_JIT=1` | 09/11/2026 | Tabela 6 |
| `python_v41_vetor_20261109_232359` | `radix_sequencial_v41.py` (`5aadc4a9…`), versão `v4.1-py-seq` | vetor contíguo (`RawArray`) | 09/11/2026 | Tabelas 4, 7 e 11 |
| `python_v4_listas_20261022_222521` | `radix_sequencial_v4.py` (`30fc16bb…`), versão `v4-py-seq` | listas nativas | 22/10/2026 | Tabela 7 |

No Java, o sha256 registrado é o de `cat` dos `.java` da pasta, em ordem alfabética (`Main…` e depois `RadixSort…`). Os nomes dos arquivos mudaram na reorganização, mas a ordem e o conteúdo não, e o sha256 continua o mesmo.

Nos CSVs das rodadas Java sequenciais, a coluna `programa` diz `java_paralelo`: é um rótulo fixo do `benchmark_java_v3.sh` (`PROGRAMA_ROTULO`). A versão correta está na coluna `versao` (`v4-java-seq`).

## Rodadas complementares (`complementares/`)

Citadas no texto da monografia, mas fora das tabelas.

| Pasta | O que é | Onde é citada |
|---|---|---|
| `c_seq_O2_reproducao_20261022_115245` | C sequencial `-O2`, mesmo executável da rodada de 09/11 (`3e5d4caa…`), medido 18 dias antes | Subseção 5.1: tempo reproduzido com diferença de 0,03% e energia com cerca de 8% |
| `java_cyclicbarrier_v3java_20261001_161758` | Java paralelo da versão anterior, com `CyclicBarrier` (`v3-java`, fontes `6de61125…`, iguais às do commit `025bfe4`) | Subseção 5.3.1: CV de 56% com 4 threads em 100 M e speedup de 4,9 com 16 threads |
| `c_afinidade_close_20260921_203707` e `c_afinidade_spread_20260921_203743` | teste preliminar de afinidade em 10 M, 3 repetições | Subseção 5.2: speedup de 1,97 (close) contra 1,85 (spread) com 2 threads |

## Como recalcular

```bash
python3 - <<'PY'
import csv, glob, statistics
for f in sorted(glob.glob('resultados/*/*/metricas_*.csv')):
    rows = list(csv.DictReader(open(f)))
    th = 'n_threads_pedidas'
    g = {}
    for r in rows:
        t = float(r['tempo_sort_s']) + float(r.get('tempo_preparo_s') or 0)
        g.setdefault((int(r['quantidade']), int(r[th])), []).append(t)
    print(f)
    for (q, n), v in sorted(g.items()):
        print(f'  {q // 10**6:>4} M  {n:>2} threads  mediana {statistics.median(v):.4f} s')
PY
```
