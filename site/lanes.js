const byId = id => document.getElementById(id)
const layouts = ['S.i..m.d.f.o.n.y', '....Simd....fony', 'S.....i..m.dfony', 'Simdfony........', '........Simdfony']
const filters = ['letters', 'digits', 'dots']
const lanes = Array.from({length: 16}, (_, i) => {
  const button = document.createElement('button')
  button.onclick = () => {
    mask ^= 1 << i
    render()
  }
  byId('lanes').append(button)
  return button
})

let layout = 0
let filter = 'letters'
let input, mask, frame
let positions = []

function selectFilter(name) {
  filter = name
  let digit = 0
  input = layouts[layout].replaceAll('.', () => name === 'dots' ? '.' : '20261228'[digit++])
  mask = 0
  for (let i = 0; i < 16; ++i) {
    if (/[A-Za-z]/.test(input[i]) === (name !== 'digits')) mask |= 1 << i
  }
  render()
}

function render() {
  const selected = []
  lanes.forEach((button, i) => {
    const keep = Boolean(mask & (1 << i))
    button.textContent = input[i]
    button.setAttribute('aria-label', 'Byte ' + i + ', ' + (input[i] === '.' ? 'period' : input[i]))
    button.setAttribute('aria-pressed', keep)
    if (keep) selected.push(i)
  })
  const word = selected.map(i => input[i]).join('')
  for (const id of filters) {
    const expected = id === 'digits' ? '20261228' : 'Simdfony'
    byId(id).setAttribute('aria-pressed', filter === id && word === expected)
  }
  byId('move').textContent = filter === 'dots' ? 'Move the dots' : 'Move the digits'
  byId('source').textContent = input
  byId('hex').textContent = '0x' + mask.toString(16).padStart(4, '0').toUpperCase()
  byId('result').textContent = (word || 'Empty') + ' · ' + word.length + ' of 16 bytes kept'
  const program = byId('program').content.textContent.replace('S2i02m6d1f2o2n8y', input).replace('0xAAA5', byId('hex').textContent)
  byId('download').href = 'data:text/plain;charset=utf-8,' + encodeURIComponent(program)
  draw(selected)
}

function draw(selected) {
  cancelAnimationFrame(frame)
  const target = selected.map(i => 34 + i * 68)
  const animate = selected.length === positions.length && !matchMedia('(prefers-reduced-motion: reduce)').matches
  const from = animate ? positions : target
  const start = performance.now()
  const width = Math.min(80, 1088 / (selected.length || 1))
  const tick = now => {
    const t = animate ? Math.min(1, (now - start) / 450) : 1
    positions = target.map((x, i) => from[i] + (x - from[i]) * t * t * (3 - 2 * t))
    let art = ''
    positions.forEach((x, i) => {
      const z = (i + 0.5) * width
      for (let k = -30; k < 30; k += 15) {
        const a = x + k, b = z + k
        art += `<path d="M${a} 0C${a} 98 ${b} 82 ${b} 180h13C${b+13} 82 ${a+13} 98 ${a+13} 0Z"/>`
      }
      art += `<text x="${z}" y="260" font-size="${width * 1.08}">${input[selected[i]]}</text>`
    })
    if (selected.length) art += `<path class="bracket" d="M1 286v9h${selected.length * width - 2}v-9"/>`
    byId('flow').innerHTML = art
    if (t < 1) frame = requestAnimationFrame(tick)
  }
  tick(start)
}

for (const name of filters) byId(name).onclick = () => selectFilter(name)
function shift(step) {
  layout = (layout + step + layouts.length) % layouts.length
  selectFilter(filter)
}
byId('prev').onclick = () => shift(-1)
byId('next').onclick = () => shift(1)
selectFilter(filter)
byId('demo').hidden = byId('snippet').hidden = false
