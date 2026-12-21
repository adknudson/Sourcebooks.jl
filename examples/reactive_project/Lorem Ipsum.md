# Lorem Ipsum Scroll Sync Test

Lorem ipsum dolor sit amet, *consectetur adipiscing elit*. Integer **suscipit**
malesuada justo, at `conversationem` non arcu. Sed do eiusmod tempor
incididunt ut labore et dolore magna aliqua. Read the [project
README](README.md), jump to [Mathematical notation](#mathematical-notation), or
visit [Example](https://example.com).

![Placeholder diagram](data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSIyNDAiIGhlaWdodD0iNjAiPjxyZWN0IHdpZHRoPSIyNDAiIGhlaWdodD0iNjAiIGZpbGw9IiNkZGQiLz48dGV4dCB4PSIxMiIgeT0iMzUiPk1hcmtkb3duIGRpYWdyYW08L3RleHQ+PC9zdmc+)

Setext Section
=============

Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut
aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in
voluptate velit esse cillum dolore eu fugiat nulla pariatur.

## Table of Contents

1. [Lists and Quotes](#lists-and-quotes)
2. [Tables](#tables)
3. [Code Blocks](#code-blocks)
4. [Mathematical Notation](#mathematical-notation)
5. [Long Lorem Sections](#long-lorem-sections)

## Lists and Quotes

- First unordered item with *emphasis* and `inline code`.
  - Nested item with a inline formula $a^2 + b^2 = c^2$.
    - Deeply nested item with **strong text**.
  - Second nested item.
- Second unordered item with a [relative link](README.md).
- Third unordered item.

1. First ordered item.
2. Second ordered item with a footnote reference[^demo].
3. Third ordered item.

3. Ordered list that starts at three.
4. Next ordered item.
5. Final ordered item.

> Lorem ipsum dolor sit amet, consectetur adipiscing elit. Integer posuere erat
> a ante venenatis dapibus posuere velit aliquet.
>
> > Nested block quote with `code` and a formula $\frac{1}{2}$.
>
> Back to the outer quote.

!!! note "Scroll Sync Demo"
    This admonition contains a paragraph with *emphasis*, `code`, and inline
    math $x^2 + y^2 = z^2$.

    - It also contains a list.
    - The list has two items.

[^demo]: A footnote with lorem ipsum dolor sit amet and a formula $\sum_{k=1}^{n} k = \frac{n(n+1)}{2}$.

## Tables

| Left aligned | Center aligned | Right aligned |
| :--- | :---: | ---: |
| Lorem ipsum | $x + 1$ | 128 |
| Dolor sit amet | $\alpha + \beta$ | 256 |
| Consectetur | `code` | 512 |
| Adipiscing elit | [README](README.md) | 1024 |

| Parameter | Description | Default |
| --- | --- | ---: |
| `syncEnabled` | Sync source and preview scrolling | `true` |
| `previewDelay` | Debounce time in milliseconds | 180 |
| `fontSize` | Base font size | 16 |
| `lineHeight` | Line height multiplier | 1.6 |

### Headings of Every Level

#### Level Four Heading

##### Level Five Heading

###### Level Six Heading

Lorem ipsum dolor sit amet, consectetur adipiscing elit.

---

## Code Blocks

Inline code examples: `x = 1`, `println("hello")`, and `sum(1:10)`.

```julia
function lorem_sum(values)
    total = 0.0
    for value in values
        total += value^2
    end
    return total
end

result = lorem_sum(1:10)
println("result = ", result)
```

```javascript
export function interpolateLine(line, anchors) {
  const next = anchors.find((anchor) => anchor.line > line);
  if (!next) return anchors[anchors.length - 1]?.top ?? 0;
  return next.top;
}
```

```toml
[compat]
julia = "1.13"
Markdown = "1.11"
```

    This is an indented code block.
    It has several lines of lorem ipsum.
        It even has a deeper indentation level.
    Donec ullamcorper nulla non metus auctor fringilla.

```math
\begin{aligned}
    a^2 + b^2 &= c^2 \\
    e^{i\pi} + 1 &= 0 \\
    \int_0^\infty e^{-x^2}\,dx &= \frac{\sqrt{\pi}}{2}
\end{aligned}
```

## Mathematical Notation

Inline math examples: $E = mc^2$, $\alpha^2 + \beta^2 = \gamma^2$,
$\sum_{k=1}^{n} k = \frac{n(n+1)}{2}$, $\lim_{x \to 0} \frac{\sin x}{x} = 1$,
and $\mathcal{L}\{f(t)\} = F(s)$.

```math
\begin{aligned}
f(x) &= \frac{1}{\sigma\sqrt{2\pi}} \exp\left(-\frac{(x-\mu)^2}{2\sigma^2}\right) \\
\frac{\partial u}{\partial t} &= \alpha \frac{\partial^2 u}{\partial x^2} \\
A &= \begin{pmatrix} 1 & 2 & 3 \\ 4 & 5 & 6 \\ 7 & 8 & 9 \end{pmatrix}
\end{aligned}
```

```math
\begin{cases}
x + y & \text{if } x > 0 \\
x - y & \text{if } x \le 0
\end{cases}
```

```math
\binom{n}{k} = \frac{n!}{k!(n-k)!}, \qquad
\vec{v} \cdot \vec{w} = \sum_{i=1}^{n} v_i w_i, \qquad
\theta \in [0, 2\pi]
```

```math
\lim_{n \to \infty} \left(1 + \frac{1}{n}\right)^n = e, \qquad
\frac{d}{dx} \sin x = \cos x, \qquad
\nabla \cdot \vec{E} = \frac{\rho}{\varepsilon_0}
```

### Inline Math in Lists

- Energy: $E = mc^2$
- Area of a circle: $A = \pi r^2$
- Euler identity: $e^{i\pi} + 1 = 0$
- Quadratic formula: $x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$

## Long Lorem Sections

### Section 1

Lorem ipsum dolor sit amet, consectetur adipiscing elit. Nullam in dui mauris.
Vivamus hendrerit arcu sed erat molestie vehicula. Sed auctor neque eu tellus
rhoncus ut eleifend nibh porttitor. Ut in nulla enim. Phasellus molestie magna
non est bibendum non venenatis nisl tempor. Suspendisse dictum feugiat nisl ut
dapibus. Mauris iaculis porttitor posuere. Praesent id metus massa, ut blandit
odio. Proin quis tortor orci. Etiam at risus et justo dignissim congue. Donec
congue lacinia dui, a porttitor lectus condimentum laoreet. Nunc eu ullamcorper
orci. Quisque eget odio ac lectus vestibulum faucibus eget in metus. In
pellentesque faucibus vestibulum. Nulla at nulla justo, eget luctus tortor.

### Section 2

Suspendisse potenti. Integer euismod pretium nisl, sed laoreet diam. Vivamus
dapibus, mauris nec malesuada fames ac turpis velit, rhoncus eu luctus et,
imperdiet posuere ante. Curabitur sodales ligula in libero. Sed dignissim
lacinia nunc. Curabitur tortor. Pellentesque nibh. Aenean quam. In scelerisque
sem at dolor. Maecenas mattis. Sed convallis tristique sem. Proin ut ligula vel
nunc egestas porttitor. Morbi lectus risus, iaculis vel, suscipit quis, luctus
non, massa. Fusce ac turpis quis ligula lacinia aliquet. Mauris ipsum. Nulla
metus metus, ullamcorper vel, tincidunt sed, euismod in, nibh.

> Quisque volutpat condimentum velit. Class aptent taciti sociosqu ad litora
> torquent per conubia nostra, per inceptos himenaeos. Nam nec ante. Sed lacinia,
> urna non tincidunt mattis, tortor neque adipiscing diam, a cursus ipsum ante
> quis turpis.

### Section 3

Aenean faucibus nibh et justo cursus id rutrum lorem imperdiet. Nunc ut sem
vitae risus tristique posuere. Integer vulputate sem a nibh rutrum consequat.
Nulla luctus eleifend purus. Ut a nisl id ante tempus hendrerit. Proin pretium.
Duis arcu tortor, suscipit eget, imperdiet nec, imperdiet iaculis, ipsum. Sed
aliquam ultrices mauris. Integer ante arcu, accumsan a, consectetuer eget,
posuere ut, mauris. Praesent adipiscing. Phasellus ullamcorper ipsum rutrum
nunc. Nunc nonummy metus. Vestibulum volutpat pretium libero. Cras id dui.
Aenean ut eros et nisl sagittis vestibulum. Nullam nulla eros, ultricies sit
amet, nonummy id, imperdiet feugiat, pede.

1. Lorem ipsum dolor sit amet.
2. Consectetur adipiscing elit.
3. Sed do eiusmod tempor incididunt.
4. Ut labore et dolore magna aliqua.
5. Ut enim ad minim veniam.

### Section 4

Sed lectus. Donec mollis hendrerit risus. Phasellus nec sem in justo
pellentesque facilisis. Etiam imperdiet imperdiet orci. Nunc nec neque.
Phasellus leo dolor, tempus non, auctor et, hendrerit quis, nisi. Curabitur
ligula sapien, tincidunt non, euismod vitae, posuere imperdiet, leo. Maecenas
malesuada. Praesent congue erat at massa. Sed cursus turpis vitae tortor. Donec
posuere vulputate arcu. Phasellus accumsan cursus velit. Vestibulum ante ipsum
primis in faucibus orci luctus et ultrices posuere cubilia Curae; Sed aliquam,
nisl at porttitor congue, elit erat euismod orci, ac placerat dolor lectus quis
orci.

```julia
# Section 4 sample code
function fibonacci(n::Int)
    n <= 1 && return n
    return fibonacci(n - 1) + fibonacci(n - 2)
end

sequence = [fibonacci(i) for i in 1:12]
```

### Section 5

Phasellus consectetuer vestibulum elit. Aenean tellus metus, bibendum sed,
posuere ac, mattis non, nunc. Vestibulum fringilla pede sit amet augue. In
turpis. Pellentesque posuere. Praesent turpis. Aenean posuere, tortor sed cursus
feugiat, nunc augue blandit nunc, eu sollicitudin urna dolor sagittis lacus.
Donec elit libero, sodales nec, volutpat a, suscipit non, turpis. Nullam
sagittis. Suspendisse pulvinar, augue ac venenatis condimentum, sem libero
volutpat nibh, nec pellentesque velit pede quis nunc.

| Formula | Value |
| --- | ---: |
| $\sin^2 \theta + \cos^2 \theta$ | 1 |
| $e^{i\pi}$ | -1 |
| $\log_b(xy)$ | $\log_b x + \log_b y$ |
| $\sqrt{a^2}$ | $|a|$ |

### Section 6

Vestibulum ante ipsum primis in faucibus orci luctus et ultrices posuere cubilia
Curae; Fusce id purus. Ut varius tincidunt libero. Phasellus dolor. Maecenas
vestibulum mollis diam. Pellentesque ut neque. Pellentesque habitant morbi
tristique senectus et netus et malesuada fames ac turpis egestas. In dui magna,
posuere eget, vestibulum et, tempor auctor, justo. In ac felis quis tortor
malesuada aliquam. Cras sagittis. Praesent nec magna ac pede imperdiet faucibus.
Nam ac elit a ante commodo tristique. Duis lacus urna, condimentum a, hendrerit
a, facilisis non, nisi. Cras magna velit, pellentesque mattis, faucibus ut,
facilisis ut, neque.

> Pellentesque habitant morbi tristique senectus et netus et malesuada fames ac
> turpis egestas.
>
> - Nested quote list item with $\Delta x$.
> - Another nested quote list item with $\Delta y$.
>
> Donec iaculis gravida nulla.

### Section 7

Donec iaculis gravida nulla. Donec quis nibh at felis congue commodo.
Praesent fermentum tempor tellus. Nullam tempus. Mauris ac felis vel velit
tristique imperdiet. Vestibulum quam nisi, pretium a, blandit et, pellentesque
a, ligula. Curabitur suscipit suscipit tellus. Phasellus consectetuer vestibulum
elit. Aenean tellus metus, bibendum sed, posuere ac, mattis non, nunc.
Vestibulum fringilla pede sit amet augue. In turpis. Pellentesque posuere.

```math
\begin{aligned}
\det(A) &= \prod_{i=1}^{n} \lambda_i \\
\operatorname{tr}(A) &= \sum_{i=1}^{n} \lambda_i \\
A^{-1} &= \frac{1}{\det(A)} \operatorname{adj}(A)
\end{aligned}
```

### Section 8

Praesent turpis. Aenean posuere, tortor sed cursus feugiat, nunc augue blandit
nunc, eu sollicitudin urna dolor sagittis lacus. Donec elit libero, sodales nec,
volutpat a, suscipit non, turpis. Nullam sagittis. Suspendisse pulvinar, augue
ac venenatis condimentum, sem libero volutpat nibh, nec pellentesque velit pede
quis nunc. Vestibulum ante ipsum primis in faucibus orci luctus et ultrices
posuere cubilia Curae; Fusce id purus. Ut varius tincidunt libero. Phasellus
dolor.

- Alpha: $f(x) = \sin x$
- Beta: $g(x) = \cos x$
- Gamma: $h(x) = \tan x$
  - Delta: $h(x) = \frac{\sin x}{\cos x}$

### Section 9

Maecenas vestibulum mollis diam. Pellentesque ut neque. Pellentesque habitant
morbi tristique senectus et netus et malesuada fames ac turpis egestas. In dui
magna, posuere eget, vestibulum et, tempor auctor, justo. In ac felis quis
tortor malesuada aliquam. Cras sagittis. Praesent nec magna ac pede imperdiet
faucibus. Nam ac elit a ante commodo tristique. Duis lacus urna, condimentum a,
hendrerit a, facilisis non, nisi. Cras magna velit, pellentesque mattis,
faucibus ut, facilisis ut, neque.

```javascript
// Section 9 sample code
const sections = [
  { title: "Lists and Quotes", lines: 42 },
  { title: "Tables", lines: 28 },
  { title: "Code Blocks", lines: 31 },
  { title: "Mathematical Notation", lines: 64 },
];

const totalLines = sections.reduce((sum, section) => sum + section.lines, 0);
console.log(`Total lines: ${totalLines}`);
```

### Section 10

Donec quis nibh at felis congue commodo. Praesent fermentum tempor tellus.
Nullam tempus. Mauris ac felis vel velit tristique imperdiet. Vestibulum quam
nisi, pretium a, blandit et, pellentesque a, ligula. Curabitur suscipit suscipit
tellus. Phasellus consectetuer vestibulum elit. Aenean tellus metus, bibendum
sed, posuere ac, mattis non, nunc. Vestibulum fringilla pede sit amet augue. In
turpis. Pellentesque posuere. Praesent turpis. Aenean posuere, tortor sed cursus
feugiat, nunc augue blandit nunc, eu sollicitudin urna dolor sagittis lacus.

### Section 11

Lorem ipsum dolor sit amet, consectetur adipiscing elit. Etiam at risus et justo
dignissim congue. Donec congue lacinia dui, a porttitor lectus condimentum
laoreet. Nunc eu ullamcorper orci. Quisque eget odio ac lectus vestibulum
faucibus eget in metus. In pellentesque faucibus vestibulum. Nulla at nulla
justo, eget luctus tortor. Nulla facilisi. Sed nec metus. Donec eget tellus non
erat lacinia fermentum. Donec in velit vel ipsum auctor pulvinar. Proin
ullamcorper urna et felis. Vestibulum iaculis lacinia est. Proin dictum
elementum velit. Fusce euismod consequat ante. Lorem ipsum dolor sit amet,
consectetuer adipiscing elit. Pellentesque sed dolor. Aliquam congue fermentum
nisl.

> Lorem ipsum dolor sit amet, consectetur adipiscing elit. Integer posuere erat a
> ante venenatis dapibus posuere velit aliquet. Aenean lacinia bibendum nulla sed
> consectetur. Cras mattis consectetur purus sit amet fermentum.

### Section 12

Morbi accumsan ipsum velit. Nam nec tellus a odio tincidunt auctor a ornare
odio. Sed non mauris vitae erat consequat auctor eu in elit. Class aptent taciti
sociosqu ad litora torquent per conubia nostra, per inceptos himenaeos. Mauris
in erat justo. Nullam ac urna eu felis dapibus condimentum sit amet a augue. Sed
non neque elit. Sed ut imperdiet nisi. Proin condimentum fermentum nunc. Etiam
pharetra, erat sed fermentum feugiat, velit mauris egestas quam, ut aliquam
massa nisl quis neque. Suspendisse in orci enim.

```math
\begin{aligned}
\zeta(s) &= \sum_{n=1}^{\infty} \frac{1}{n^s} \\
\int_{-\infty}^{\infty} e^{-x^2}\,dx &= \sqrt{\pi} \\
\mathcal{F}\{f(x)\}(k) &= \int_{-\infty}^{\infty} f(x)e^{-2\pi i k x}\,dx
\end{aligned}
```

### Section 13

Vestibulum suscipit nulla quis orci. Nam commodo suscipit quam. Quisque
porttitor, nulla vitae posuere iaculis, arcu nisl dignissim dolor, a pretium mi
sem ut ipsum. Cras ultricies mi eu turpis hendrerit fringilla. Vestibulum ante
ipsum primis in faucibus orci luctus et ultrices posuere cubilia Curae; In ac
dui quis mi consectetuer lacinia. Nam pretium turpis et arcu. Duis arcu tortor,
suscipit eget, imperdiet nec, imperdiet iaculis, ipsum. Sed aliquam ultrices
mauris. Integer ante arcu, accumsan a, consectetuer eget, posuere ut, mauris.
Praesent adipiscing.

1. First nested step
   1. Sub-step with `inline code`
   2. Sub-step with $a_i^2$
2. Second nested step
   - Bullet inside ordered list
   - Another bullet
3. Third nested step

### Section 14

Praesent adipiscing. Phasellus ullamcorper ipsum rutrum nunc. Nunc nonummy metus.
Vestibulum volutpat pretium libero. Cras id dui. Aenean ut eros et nisl sagittis
vestibulum. Nullam nulla eros, ultricies sit amet, nonummy id, imperdiet
feugiat, pede. Sed lectus. Donec mollis hendrerit risus. Phasellus nec sem in
justo pellentesque facilisis. Etiam imperdiet imperdiet orci. Nunc nec neque.
Phasellus leo dolor, tempus non, auctor et, hendrerit quis, nisi.

| Latin | English | Notes |
| --- | --- | --- |
| Lorem ipsum | Pain itself | Placeholder text |
| Dolor sit amet | Pain sit loved | Example phrase |
| Consectetur | Adipiscing | Elit phrase |
| Sed do eiusmod | Tempor incididunt | Example phrase |
| Ut labore | Et dolore | Magna aliqua |

### Section 15

Curabitur ligula sapien, tincidunt non, euismod vitae, posuere imperdiet, leo.
Maecenas malesuada. Praesent congue erat at massa. Sed cursus turpis vitae
tortor. Donec posuere vulputate arcu. Phasellus accumsan cursus velit.
Vestibulum ante ipsum primis in faucibus orci luctus et ultrices posuere cubilia
Curae; Sed aliquam, nisl at porttitor congue, elit erat euismod orci, ac
placerat dolor lectus quis orci. Phasellus consectetuer vestibulum elit. Aenean
tellus metus, bibendum sed, posuere ac, mattis non, nunc. Vestibulum fringilla
pede sit amet augue. In turpis. Pellentesque posuere. Praesent turpis.

> **Final quote:** Donec iaculis gravida nulla. Donec quis nibh at felis congue
> commodo. Praesent fermentum tempor tellus. Nullam tempus. Mauris ac felis vel
> velit tristique imperdiet.

### Section 16

Phasellus nec sem in justo pellentesque facilisis. Etiam imperdiet imperdiet
orci. Nunc nec neque. Phasellus leo dolor, tempus non, auctor et, hendrerit quis,
nisi. Curabitur ligula sapien, tincidunt non, euismod vitae, posuere imperdiet,
leo. Maecenas malesuada. Praesent congue erat at massa. Sed cursus turpis vitae
tortor. Donec posuere vulputate arcu. Phasellus accumsan cursus velit.

```julia
# Section 16 sample code
using Statistics

data = [12.0, 18.5, 14.2, 21.7, 19.1, 16.8, 23.4]
summary = (
    mean = mean(data),
    median = median(data),
    spread = maximum(data) - minimum(data),
)
@show summary
```

### Section 17

Vestibulum ante ipsum primis in faucibus orci luctus et ultrices posuere cubilia
Curae; In ac dui quis mi consectetuer lacinia. Nam pretium turpis et arcu. Duis
arcu tortor, suscipit eget, imperdiet nec, imperdiet iaculis, ipsum. Sed
aliquam ultrices mauris. Integer ante arcu, accumsan a, consectetuer eget,
posuere ut, mauris. Praesent adipiscing. Phasellus ullamcorper ipsum rutrum
nunc. Nunc nonummy metus. Vestibulum volutpat pretium libero. Cras id dui.
Aenean ut eros et nisl sagittis vestibulum.

### Section 18

Nullam nulla eros, ultricies sit amet, nonummy id, imperdiet feugiat, pede. Sed
lectus. Donec mollis hendrerit risus. Phasellus nec sem in justo pellentesque
facilisis. Etiam imperdiet imperdiet orci. Nunc nec neque. Phasellus leo dolor,
tempus non, auctor et, hendrerit quis, nisi. Curabitur ligula sapien, tincidunt
non, euismod vitae, posuere imperdiet, leo. Maecenas malesuada. Praesent congue
erat at massa. Sed cursus turpis vitae tortor. Donec posuere vulputate arcu.

```math
\begin{aligned}
\oint_{\partial \Omega} \vec{F} \cdot d\vec{r}
  &= \iint_{\Omega} (\nabla \times \vec{F}) \cdot d\vec{S} \\
\iiint_V (\nabla \cdot \vec{F})\,dV
  &= \oint_{\partial V} \vec{F} \cdot d\vec{S} \\
\frac{\partial^2 u}{\partial t^2}
  &= c^2 \nabla^2 u
\end{aligned}
```

### Section 19

Phasellus accumsan cursus velit. Vestibulum ante ipsum primis in faucibus orci
luctus et ultrices posuere cubilia Curae; Sed aliquam, nisl at porttitor congue,
elit erat euismod orci, ac placerat dolor lectus quis orci. Phasellus
consectetuer vestibulum elit. Aenean tellus metus, bibendum sed, posuere ac,
mattis non, nunc. Vestibulum fringilla pede sit amet augue. In turpis.
Pellentesque posuere. Praesent turpis. Aenean posuere, tortor sed cursus feugiat,
nunc augue blandit nunc, eu sollicitudin urna dolor sagittis lacus.

### Section 20

Donec elit libero, sodales nec, volutpat a, suscipit non, turpis. Nullam
sagittis. Suspendisse pulvinar, augue ac venenatis condimentum, sem libero
volutpat nibh, nec pellentesque velit pede quis nunc. Vestibulum ante ipsum
primis in faucibus orci luctus et ultrices posuere cubilia Curae; Fusce id
purus. Ut varius tincidunt libero. Phasellus dolor. Maecenas vestibulum mollis
diam. Pellentesque ut neque. Pellentesque habitant morbi tristique senectus et
netus et malesuada fames ac turpis egestas.

1. Final ordered item one
2. Final ordered item two
3. Final ordered item three
4. Final ordered item four
5. Final ordered item five
6. Final ordered item six
7. Final ordered item seven
8. Final ordered item eight

### Section 21

In dui magna, posuere eget, vestibulum et, tempor auctor, justo. In ac felis
quis tortor malesuada aliquam. Cras sagittis. Praesent nec magna ac pede
imperdiet faucibus. Nam ac elit a ante commodo tristique. Duis lacus urna,
condimentum a, hendrerit a, facilisis non, nisi. Cras magna velit, pellentesque
mattis, faucibus ut, facilisis ut, neque. Donec iaculis gravida nulla. Donec
quis nibh at felis congue commodo. Praesent fermentum tempor tellus. Nullam
tempus. Mauris ac felis vel velit tristique imperdiet. Vestibulum quam nisi,
pretium a, blandit et, pellentesque a, ligula.

```math
\begin{aligned}
P(A \mid B) &= \frac{P(B \mid A) P(A)}{P(B)} \\
\mathbb{E}[X] &= \sum_{i=1}^{n} x_i P(X = x_i) \\
\operatorname{Var}(X) &= \mathbb{E}[X^2] - (\mathbb{E}[X])^2
\end{aligned}
```

### Section 22

Curabitur suscipit suscipit tellus. Phasellus consectetuer vestibulum elit.
Aenean tellus metus, bibendum sed, posuere ac, mattis non, nunc. Vestibulum
fringilla pede sit amet augue. In turpis. Pellentesque posuere. Praesent turpis.
Aenean posuere, tortor sed cursus feugiat, nunc augue blandit nunc, eu
sollicitudin urna dolor sagittis lacus. Donec elit libero, sodales nec, volutpat
a, suscipit non, turpis.

| Step | Action | Result |
| :---: | --- | --- |
| 1 | Scroll editor | Preview follows |
| 2 | Scroll preview | Editor follows |
| 3 | Toggle sync | Both panes stop syncing |
| 4 | Resize split | Anchors refresh |
| 5 | Typeset math | Layout refreshes |

### Section 23

Nullam sagittis. Suspendisse pulvinar, augue ac venenatis condimentum, sem
libero volutpat nibh, nec pellentesque velit pede quis nunc. Vestibulum ante
ipsum primis in faucibus orci luctus et ultrices posuere cubilia Curae; Fusce id
purus. Ut varius tincidunt libero. Phasellus dolor. Maecenas vestibulum mollis
diam. Pellentesque ut neque. Pellentesque habitant morbi tristique senectus et
netus et malesuada fames ac turpis egestas.

> Block quote near the end with inline math $e^{i\theta} = \cos\theta + i\sin\theta$
> and a [link](README.md).

### Section 24

In dui magna, posuere eget, vestibulum et, tempor auctor, justo. In ac felis
quis tortor malesuada aliquam. Cras sagittis. Praesent nec magna ac pede
imperdiet faucibus. Nam ac elit a ante commodo tristique. Duis lacus urna,
condimentum a, hendrerit a, facilisis non, nisi. Cras magna velit, pellentesque
mattis, faucibus ut, facilisis ut, neque. Donec iaculis gravida nulla. Donec
quis nibh at felis congue commodo. Praesent fermentum tempor tellus.

```toml
[scroll]
enabled = true
preview_delay_ms = 180
feedback_guard_ms = 150
```

### Section 25

Praesent fermentum tempor tellus. Nullam tempus. Mauris ac felis vel velit
tristique imperdiet. Vestibulum quam nisi, pretium a, blandit et, pellentesque a,
ligula. Curabitur suscipit suscipit tellus. Phasellus consectetuer vestibulum
elit. Aenean tellus metus, bibendum sed, posuere ac, mattis non, nunc.
Vestibulum fringilla pede sit amet augue. In turpis. Pellentesque posuere.
Praesent turpis. Aenean posuere, tortor sed cursus feugiat, nunc augue blandit
nunc, eu sollicitudin urna dolor sagittis lacus.

```math
\begin{aligned}
S(\omega) &= \int_{-\infty}^{\infty} s(t)e^{-i\omega t}\,dt \\
s(t) &= \frac{1}{2\pi} \int_{-\infty}^{\infty} S(\omega)e^{i\omega t}\,d\omega \\
\sum_{k=0}^{n} \binom{n}{k} x^k y^{n-k} &= (x + y)^n
\end{aligned}
```

### Section 26

Donec elit libero, sodales nec, volutpat a, suscipit non, turpis. Nullam
sagittis. Suspendisse pulvinar, augue ac venenatis condimentum, sem libero
volutpat nibh, nec pellentesque velit pede quis nunc. Vestibulum ante ipsum
primis in faucibus orci luctus et ultrices posuere cubilia Curae; Fusce id
purus. Ut varius tincidunt libero. Phasellus dolor. Maecenas vestibulum mollis
diam. Pellentesque ut neque.

### Section 27

Pellentesque habitant morbi tristique senectus et netus et malesuada fames ac
turpis egestas. In dui magna, posuere eget, vestibulum et, tempor auctor, justo.
In ac felis quis tortor malesuada aliquam. Cras sagittis. Praesent nec magna ac
pede imperdiet faucibus. Nam ac elit a ante commodo tristique. Duis lacus urna,
condimentum a, hendrerit a, facilisis non, nisi.

- Lorem ipsum dolor sit amet
- Consectetur adipiscing elit
- Sed do eiusmod tempor
- Incididunt ut labore et dolore
- Magna aliqua

### Section 28

Cras magna velit, pellentesque mattis, faucibus ut, facilisis ut, neque. Donec
iaculis gravida nulla. Donec quis nibh at felis congue commodo. Praesent
fermentum tempor tellus. Nullam tempus. Mauris ac felis vel velit tristique
imperdiet. Vestibulum quam nisi, pretium a, blandit et, pellentesque a, ligula.
Curabitur suscipit suscipit tellus. Phasellus consectetuer vestibulum elit.
Aenean tellus metus, bibendum sed, posuere ac, mattis non, nunc.

```julia
# Section 28 sample code
function newton_sqrt(x; tolerance=1e-12, max_steps=100)
    guess = x / 2
    for _ in 1:max_steps
        next = (guess + x / guess) / 2
        abs(next - guess) < tolerance && return next
        guess = next
    end
    return guess
end

@show newton_sqrt(2.0)
```

### Section 29

Vestibulum fringilla pede sit amet augue. In turpis. Pellentesque posuere.
Praesent turpis. Aenean posuere, tortor sed cursus feugiat, nunc augue blandit
nunc, eu sollicitudin urna dolor sagittis lacus. Donec elit libero, sodales nec,
volutpat a, suscipit non, turpis. Nullam sagittis. Suspendisse pulvinar, augue
ac venenatis condimentum, sem libero volutpat nibh, nec pellentesque velit pede
quis nunc.

### Section 30

Vestibulum ante ipsum primis in faucibus orci luctus et ultrices posuere
cubilia Curae; Fusce id purus. Ut varius tincidunt libero. Phasellus dolor.
Maecenas vestibulum mollis diam. Pellentesque ut neque. Pellentesque habitant
morbi tristique senectus et netus et malesuada fames ac turpis egestas. In dui
magna, posuere eget, vestibulum et, tempor auctor, justo. In ac felis quis
tortor malesuada aliquam. Cras sagittis. Praesent nec magna ac pede imperdiet
faucibus. Nam ac elit a ante commodo tristique. Duis lacus urna, condimentum a,
hendrerit a, facilisis non, nisi. Cras magna velit, pellentesque mattis,
faucibus ut, facilisis ut, neque.

---

## End of Document

Lorem ipsum dolor sit amet, consectetur adipiscing elit. Donec iaculis gravida
nulla. Donec quis nibh at felis congue commodo. Praesent fermentum tempor
tellus. Nullam tempus. Mauris ac felis vel velit tristique imperdiet.

Final inline formula: $\int_0^1 x^n\,dx = \frac{1}{n+1}$.
