# Math examples

A note that exercises formulas: inline, display and fenced, valid and invalid.

## Inline

The area of a circle is $A = \pi r^2$, and its perimeter is $2\pi r$.

Several on one line: $a$, $b^2$, $c_{n+1}$ and $\sqrt{x}$ together.

$x + y$ opens this line, and this line ends with $z^3$

Inside emphasis: *the ratio $\frac{a}{b}$ stays* and **bold $\alpha$ too**.

- A list item with $e^{i\pi} + 1 = 0$ in it.
- Another with $\sum_{k=1}^{n} k$.

> A quote holds $\int_0^1 x\,dx$ as well.

### A heading with $\lambda$ in it

| Quantity | Formula |
|---|---|
| Energy | $E = mc^2$ |
| Momentum | $p = mv$ |

## Display

$$E = mc^2$$

$$
\frac{a}{b} + \frac{c}{d} = \frac{ad + bc}{bd}
$$

```math
\sqrt[3]{x^3 + y^3}
```

## Shapes

Fractions: $\frac{1}{2}$, nested $\frac{1}{1 + \frac{1}{x}}$.

Roots: $\sqrt{2}$ and $\sqrt[n]{x}$.

Scripts: $x_i^2$, $a_{i,j}^{(k)}$, $e^{-x^2/2}$.

Greek: $\alpha \beta \gamma \delta \epsilon \theta \lambda \mu \pi \sigma \phi \omega$ and $\Gamma \Delta \Theta \Lambda \Pi \Sigma \Phi \Omega$.

$$\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}$$

$$\int_{-\infty}^{\infty} e^{-x^2} \, dx = \sqrt{\pi}$$

$$\prod_{p \text{ prime}} \frac{1}{1 - p^{-s}}$$

$$\lim_{x \to 0} \frac{\sin x}{x} = 1$$

$$
\begin{pmatrix} a & b \\ c & d \end{pmatrix}
\begin{bmatrix} 1 & 0 \\ 0 & 1 \end{bmatrix}
$$

$$
f(x) = \begin{cases} x & x \ge 0 \\ -x & x < 0 \end{cases}
$$

$$
\begin{aligned}
a &= b + c \\
d &= e + f + g
\end{aligned}
$$

Accents: $\hat{x}$, $\bar{y}$, $\vec{v}$, $\dot{q}$.

Delimiters: $\left( \frac{a}{b} \right)$ and $\left[ x \right]$.

Text: $x = 1 \text{ when } y = 2$.

Operators: $\sin x$, $\log y$, $\operatorname{tr} A$.

Arrows: $a \to b$, $A \Rightarrow B$, $x \mapsto x^2$.

Sets: $A \cup B$, $A \cap B$, $x \in \mathbb{R}$, $\emptyset \subset S$.

Binomials: $\binom{n}{k}$.

Unicode: $α + β = γ$.

$$
f(x) = a_0 + a_1 x + a_2 x^2 + a_3 x^3 + a_4 x^4 + a_5 x^5 + a_6 x^6 + a_7 x^7 + a_8 x^8 + a_9 x^9 + a_{10} x^{10} + a_{11} x^{11} + a_{12} x^{12}
$$

## Not math

It costs $5 and $10 at most.

An escaped \$ stays a dollar.

A dollar with a blank inside, $ x$, is not math.

Math next to a [link](./other.md) $y$ and $[x](y)$ here.

Code keeps its dollars: `$x$` and `$$y$$`.

## Invalid

Unknown command: $\notacommand{x}$.

Unbalanced braces: $\frac{a}{b$.

$$ $$

## Pathological

Deep nesting: ${{{{{{{{{{{{{{{{{{{{x}}}}}}}}}}}}}}}}}}}}$.
