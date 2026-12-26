# Nimony: неверный `float32` в NEON `dup` на ARM64

**25 декабря 2026 года · Диагноз подтверждён, локальное исправление проверено.** [Патч для репозитория Nimony](nimony-arm64-vdup.patch) относится к [официальному `master` `c50870a19c00524c77dc1768ba84056b3a5e3d4a`](https://github.com/nim-lang/nimony/commit/c50870a19c00524c77dc1768ba84056b3a5e3d4a). В upstream он не отправлен. Версия Simdfony для проверки — `015c8fc5173bdf0db2c227a6ce67d2d6a2dec384`. Библиотека при сравнении не менялась.

## Итог

`nimony n --cpu:arm64` мог **без предупреждения сгенерировать неверный результат**: векторная часть цикла получала младшие 32 бита binary64, а скалярный остаток — правильный binary32. Причина в ARM64-реализации `VdupOp` в Arkham. Исправление — **одна исполняемая строка** с указанием размера скалярного операнда. Отключать оптимизатор, запрещать литералы, менять `Pack` или исправлять кодировщик инструкций не требуется.

После правки прошли 30 из 30 клиентов Simdfony вместо 24 из 30. В отдельной проверке 24 литералов `float32` число неверных результатов на ARM64 упало с 1 656 до 0 из 2 088. Векторные инструкции остались в коде. Проверено на Linux x86-64 с QEMU user-mode 11.1.4, не на физическом Arm и не на macOS. Это решение **первого** из двух блокеров [архитектурного аудита](architecture-v2.ru.md#nimony); к сбою `cmp` на native amd64 оно не относится.

## 1. Воспроизведение без Simdfony

Сохранить как `literal.nim` в корне Nimony:

```nim
import std/syncio
func fill(x: var array[4,float32]) {.noinline.} =
  for i in 0 ..< x.len: x[i] = 3.25'f32
var a = default(array[4,float32])
fill(a)
for v in a: echo v
```

```sh
mkdir -p build
bin/nimony n -d:release --opt:speed --cpu:arm64 --nimcache:build/lit-before.cache \
  -o:./build/lit-before literal.nim
qemu-aarch64 ./build/lit-before
llvm-objdump -d ./build/lit-before
```

| Программа | До | После |
|---|---|---|
| `array[4,float32]`, `--opt:speed` или `--opt:size` | 4 × `0.0` | 4 × `3.25` |
| Та же, `--opt:none` | 4 × `3.25` | 4 × `3.25` |
| `var openArray[float32]`, 9 элементов, заполнить `3.25'f32` | 8 × `0.0`, затем `3.25` | 9 × `3.25` |
| На девяти двойках выполнить `x[i] = x[i] * 2'f32 + 3.25'f32` | 8 × `0.0`, затем `7.25` | 9 × `7.25` |
| Заполнить девять `float32` параметром `2'f32`, не литералом в теле | 9 × `2.0` | 9 × `2.0` |
| Заполнить девять `float64` значением `3.25'f64` | 9 × `3.25` | 9 × `3.25` |

Триггер — размножение литерала на полосы вектора, не сам тип `array`. Поэтому возможна ошибка даже при обработке одного пользовательского элемента: внутри `F32x4.splat` создаётся полный пакет. В контрольном клиенте Simdfony неверны были и явный `F32x4.splat(3.25'f32)` с записью, и `simdLoop` с константой на длинах 1, 4 и 9 при `simd128`. После исправления все 18 проверенных значений равны `3.25`.

## 2. Где теряется разрядность

Номера строк даны до исправления. Входные программы, опции и версии всех инструментов, кроме Arkham, сохранялись одинаковыми. Для минимальной программы тело оптимизированного `.oc.nif` совпадает после нормализации корневых путей и служебного индекса.

1. [Shoggoth, `vectorizer.nim:1147–1181`](https://github.com/nim-lang/nimony/blob/c50870a19c00524c77dc1768ba84056b3a5e3d4a/src/lengc/shoggoth/vectorizer.nim#L1147-L1181) сохраняет суффикс и передаёт ширину. В реальном NIF, без координат: `(instr vdup.vec. (suf 3.25 "f32") 32)`. Ширина не потеряна на входе в Arkham. Формальная декларация `vdup` общая; ширину конкретной операции задаёт **последний аргумент**, не размер вектора 128 бит.
2. [Arkham, `risc/value.nim:4719–4744`](https://github.com/nim-lang/nimony/blob/c50870a19c00524c77dc1768ba84056b3a5e3d4a/src/arkham/risc/value.nim#L4719-L4744) читает `bits=32`, но передаёт в `emitFValue` пустое место назначения `dontCare` без типа. Позже при генерации `dup` ширину использует правильно, но уже поздно.
3. [`emitFValue`, строки 2967–2985 и 3065–3072](https://github.com/nim-lang/nimony/blob/c50870a19c00524c77dc1768ba84056b3a5e3d4a/src/arkham/risc/value.nim#L2967-L2985) разворачивает `SufC` и обрабатывает `FloatLit`. Если у назначения нет типа `AFloat`, выбирает `defaultFloatSlot()` — на ARM64 это 8 байт. В регистр попадает `0x400a000000000000` (binary64) вместо `0x40500000` (binary32).
4. [Nifasm, `arm64/instr.nim:1820–1831`](https://github.com/nim-lang/nimony/blob/c50870a19c00524c77dc1768ba84056b3a5e3d4a/src/nifasm/arm64/instr.nim#L1820-L1831) корректно кодирует `dup … .4s`. NEON копирует младшее слово, а не конвертирует число. В случае `3.25` это ноль. Для `0.10000000149011612'f32` в пробе получено `0xa0000000` вместо `0x3dcccccd`: результат не обязан быть нулём.

Машинный код одного и того же прямого теста Arkham:

```diff
 mov    x14, #0
-movk   x14, #0x400a, lsl #48
-fmov   d16, x14
+movk   x14, #0x4050, lsl #16
+fmov   s16, w14
 dup    v8.4s, v16.s[0]
```

Дополнительно в `literal.nim` обе сборки исполняли `fmov` и `dup` в `fill`: в трассе QEMU с `-one-insn-per-tb -d in_asm,exec` есть адреса обеих инструкций, сопоставленные с дизассемблированием. В этом бинарнике это `0x400190` и `0x400194`; в другой сборке находить их заново.

**Почему обнаружилось при обновлении.** В отдельной контрольной сборке заменён только исходник векторизатора на вариант из родителя [`c1208e1d` (#3617)](https://github.com/nim-lang/nimony/commit/c1208e1d583d18981b737632e5159fce503ac5e5), с тем же неисправленным бинарником Arkham. Для `array[4]` исчезла `dup .4s` и результат стал правильным. Для `openArray` неверные восемь элементов сохранились. Расширение распознавания `at` сделало дефект видимым на фиксированных массивах, но дефект материализации существовал и без него. Это контроль отдельного компонента, а не утверждение о первом исторически сломанном коммите.

## 3. Исправление и защита от возврата ошибки

В `src/arkham/risc/value.nim`, в ветви `VdupOp`:

```diff
       let bits = g.vecLaneBits(argCurs[1])
       var fv = dontCare
+      fv.typ = AsmSlot(cls: AFloat, size: bits div 8, align: bits div 8)
       g.emitFValue(argCurs[0], fv)
```

`vecLaneBits` уже разрешает только 32 и 64. `emitFValue` умеет загружать оба формата, если получает правильный размер. Тип передан без принудительного назначения физического регистра. Для 64 бит размер остаётся 8, для 32 становится 4. Аналогичный приём уже есть в этом файле для преобразований чисел (`3438`, `3481`), а x64 задаёт размер в `vecDupSource`. Не нужно глобально менять обработку `SufC` или поведение всех нетипизированных литералов. Поддержка выгрузки векторных регистров в стек — другой вопрос.

Патч меняет два файла: **12 добавленных строк и 1 удалённая** с учётом комментариев и обновления смещения `.indexat`. В существующий `tests/native/arkham/a64_vec_instr.c.nif` добавлен вызов `vdup` с суффиксом `f32` и шириной 32, запись 128 бит и сравнение каждого из четырёх слов с `1078984704u` (`0x40500000`). Неправильная полоса даёт код выхода 1–4. Старая проверка `float64` сохранена. Этот тест работает даже если будущий оптимизатор перестанет распознавать исходный цикл. Никаких исключений в списках тестового раннера не добавлено.

## 4. Результаты проверок

Сборка хост-инструментов — Nim 2.4.4. Контрольные и исправленные приложения собирались с отдельными кэшами. Новый `bin/hastur build arkham` дал побитово тот же бинарник, что и отдельно собранный исправленный Arkham.

| Проверка | До | После |
|---|---|---|
| Расширенный `a64_vec_instr.c.nif`, `linux_arm64`, QEMU | exit 1 | exit 0 |
| Та же фикстура, `x64` | exit 0 | exit 0, бинарники совпали побитово |
| Уже имеющийся `tests/nimony/opt/topt_vec_ptr_access.nim`, `n --cpu:arm64 --opt:speed` | Последняя строка `0.0 0.0` вопреки эталону | `1.5 1.5`, совпал весь вывод |
| Побитовая проверка `float32`, `n` ARM64 speed | 1 656 несовпадений из 2 088 | 0 из 2 088 |
| Побитовая проверка `float64`, `n` ARM64 speed | 0 из 1 044 | 0 из 1 044 |
| Те же данные на `n` ARM64 none, `n` amd64 speed, `c` GCC 16.2.1 | 0 из 3 132 в каждом режиме | 0 из 3 132 в каждом режиме |
| Simdfony, Linux `n --cpu:arm64 -d:release` | 24/30 клиентов и 4/4 примера | **30/30 клиентов и 4/4 примера** |

**Штатный раннер Nimony.** `nim c -r --hints:off tests/native/tester.nim` с итоговым патчем завершился с кодом 0. В том числе Linux ARM64 под QEMU — 296/296, два режима нехватки регистров (`k=3`, обычные перемещения и `moves=late`) — по 295/295. Раннер учитывает один известный сбой стресс-набора отдельно; расширенная SIMD-фикстура не исключалась и прошла также при отдельном запуске в обоих режимах. На x64 — 304/304 и три стресс-режима по 302/302 с учётом штатных исключений. Darwin ARM64 — только сборка, не выполнение. Неприменимые или отсутствующие в окружении проверки, включая системные эмуляторы RV32/Cortex-M, AVR и часть проверок MinGW, раннер пропустил. Это не полный `hastur all`.

**Полосы и хвосты.** Проверялись 24 литерала `float32` и 12 `float64`, включая `±0`, крайние конечные значения, для `float32` — минимальный субнормал, максимальный субнормал и минимальное нормальное значение. Длины: 0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17. Эталон — Python `struct.pack` вне компилируемого клиента. Сравнение по битам, не по печатному виду. Все ошибки до исправления пришлись на полные блоки; каждое наблюдение совпало с моделью «младшее слово binary64 в векторной части, правильный float32 в остатке». Число `dup` в оптимизированных проверочных бинарниках сохранилось: 24 для `float32`, 12 для `float64`.

**Simdfony.** Ранее падали `core`, `numericPolicies`, `forbiddenBindings`, `multiversion`, `pluginbindings`, `loopInputs`. Повторный запуск этих шести исправленных клиентов и прямой фикстуры на двух моделях QEMU (`cortex-a53`, `max`) успешен. Дополнительно прошли 15/15 дифференциальных запусков ARM64: три seed (`20261224`, `42`, `17`), по 16 выражений, пять сочетаний `Auto/Padded`, `Auto/Scalar`, `Fixed/Padded`, `Fixed/Scalar`, `Scalar/Padded`. Это не тест всех возможных формул.

**Дополнительная проверка `tests/nimony/opt`.** Принудительная кросс-сборка всех 38 файлов на ARM64, без фильтров штатного раннера: 31 → 32 совпадения обычного вывода, один ожидаемый отрицательный тест в обеих версиях. Пять программ не собраны с обеих сторон: `topt_cstring_literal_index`, `topt_emit_inline_param`, `topt_emit_names_location`, `topt_emit_noinline_callee`, `topt_keepoverflow_folded`. Не считать этот прогон полностью зелёным. Единственное изменение результата — исправление `topt_vec_ptr_access`.

## 5. Как повторить и передать исправление в upstream

Из чистого checkout Nimony на указанном SHA, с инициализированным `vendor/mimalloc`, установленными Nim 2.4.4 и QEMU user-mode. Переменная `PATCH` — **абсолютный** путь к `nimony-arm64-vdup.patch`. Это патч для Nimony, а не для Simdfony. Не применять его одновременно с полным патчем и по частям: ниже вариант по частям, чтобы сначала показать падение.

```bash
set -euo pipefail
test "$(git rev-parse HEAD)" = c50870a19c00524c77dc1768ba84056b3a5e3d4a
git apply --check "$PATCH"
nim c -d:release -r src/hastur/hastur.nim build all
mkdir -p build
fixture() {
  bin/arkham -a:linux_arm64 -o:"build/$1.asm.nif" tests/native/arkham/a64_vec_instr.c.nif
  bin/nifasm -o:"build/$1" "build/$1.asm.nif"
}
git apply --include='tests/native/arkham/a64_vec_instr.c.nif' "$PATCH"
fixture before
rc=0; qemu-aarch64 ./build/before || rc=$?
test "$rc" = 1

git apply --include='src/arkham/risc/value.nim' "$PATCH"
bin/hastur build arkham
fixture after
qemu-aarch64 ./build/after                 # ожидается exit 0
git diff --check

# Проверка через весь компилятор, включая распознавание цикла.
t=tests/nimony/opt/topt_vec_ptr_access
bin/nimony n -d:release --cpu:arm64 --opt:speed --nimcache:build/vdup-opt.cache \
  -o:./build/vdup-opt "$t.nim"
qemu-aarch64 ./build/vdup-opt | diff -u "$t.output" -
```

Для применения целиком в чистой копии достаточно `git apply "$PATCH"` и сборки инструментов. Для повторного прогона Simdfony из его корня с новым именем кэша: `NIMONY=/абсолютный/путь/к/nimony/bin/nimony RUNNER=qemu-aarch64 tools/test.sh --suite arm-vdup n -d:release --cpu:arm64`. Перед сборкой убрать `SHOGGOTH_NO_VECTORIZE`, не использовать старые кэши контрольного варианта. `nimony check` и компиляция через C не заменяют эту проверку.

### Независимая побитовая проба

Следующий Python 3 скрипт запускается в каталоге Nimony (или с переменной `NIMONY`, указывающей на нужный драйвер). Нужен `qemu-aarch64` в `PATH`. По одному прогону на каждую версию. Генерируем точные десятичные записи конечных значений и просим скомпилированный клиент вернуть **целые биты**. Внешний эталон не зависит от того, как Nimony преобразует тестируемый литерал. Отрицательный ноль проверяется по знаковому биту. Нулевой размер проверяет сам вызов, но не добавляет наблюдений.

```python
import os, random, struct, subprocess, tempfile
from pathlib import Path

rng = random.Random(3617)
lengths = [0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17]
f32 = [0, 0x80000000, 1, 0x007fffff, 0x00800000, 0x3dcccccd,
       0x3f800001, 0x3fc00000, 0x40500000, 0xc0200000, 0x7f7fffff]
f64 = [0, 0x8000000000000000, 0x0010000000000000, 0x3fb999999999999a,
       0x3ff0000000000001, 0x400a000000000000, 0xc004000000000000, 0x7fefffffffffffff]
wrong = 0
for w, values, fmt, extra, limit in [(32, f32, '>f', 13, 0x7f800000),
                                    (64, f64, '>d', 4, 0x7ff0000000000000)]:
    values += [rng.randrange(1 << (w-1)) % limit for _ in range(extra)]
    lines = ['import std/syncio', f'var xs = default(array[17,float{w}])']
    expected = []
    for i, u in enumerate(values):
        x = struct.unpack(fmt, u.to_bytes(w//8, 'big'))[0]
        lines += [f'func fill{i}(x: var openArray[float{w}]) {{.noinline.}} =',
                  f"  for i in 0 ..< x.len: x[i] = {x!r}'f{w}",
                  f'for n in {lengths}:', f'  fill{i}(xs.toOpenArray(0,n-1))',
                  f'  for j in 0 ..< n: echo cast[uint{w}](xs[j])']
        expected += [u] * sum(lengths)
    with tempfile.TemporaryDirectory() as temp:
        d = Path(temp)
        src = d / f'bits{w}.nim'
        src.write_text('\n'.join(lines) + '\n')
        subprocess.run([os.environ.get('NIMONY', 'bin/nimony'), 'n', '-d:release',
                        '--cpu:arm64', '--opt:speed', '--silentMake',
                        f'--nimcache:{d}/cache', f'-o:{d}/probe', str(src)], check=True)
        got = list(map(int, subprocess.check_output(['qemu-aarch64', str(d/'probe')]).split()))
    if len(got) != len(expected): raise RuntimeError('wrong number of lanes')
    errors = sum(a != b for a, b in zip(got, expected))
    print(f'f{w}: {errors} errors / {len(expected)}')
    wrong += errors
raise SystemExit(int(wrong != 0))
```

## 6. Рекомендация

Отправить в Nimony отдельный PR `arkham arm64: materialize vdup literals at lane width` с приложенным тестом. Перед выпуском желательно повторить на реальном AArch64. Не переносить компенсацию в `splat` или плагины Simdfony: обычные циклы без библиотеки остаются подвержены тому же дефекту. Не снимать с исходного `c50870a1` ограничение на оптимизированный native ARM64: оно снимается для проверенной исправленной сборки, а не для неизменённого upstream SHA. Не менять общий `nimony.rev` только на основании этого результата — второй блокер на x64 остаётся отдельной задачей.
