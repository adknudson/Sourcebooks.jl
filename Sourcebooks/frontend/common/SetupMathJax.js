let setupDone = false;
let readyPromise = null;
let typesetChain = Promise.resolve();

function mathJaxSource() {
  return document.head.querySelector(
    `link[rel="sourcebooks-external-source"][id="MathJax-script"]`,
  );
}

/**
 * Configure MathJax and load the pinned browser bundle after the page is idle.
 * The returned promise resolves when MathJax can typeset formulas.
 */
export function setupMathJax() {
  if (setupDone) return readyPromise;
  setupDone = true;

  let resolveReady;
  let rejectReady;
  readyPromise = new Promise((resolve, reject) => {
    resolveReady = resolve;
    rejectReady = reject;
  });

  window.MathJax = {
    options: {
      ignoreHtmlClass: "no-MathJax",
      processHtmlClass: "tex",
    },
    startup: {
      // MathJax loads asynchronously, so it typesets content present at startup.
      typeset: true,
      ready: () => {
        const startup = window.MathJax.startup;
        startup.defaultReady();
        Promise.resolve(startup.promise).then(resolveReady, rejectReady);
      },
    },
    tex: {
      inlineMath: [
        ["$", "$"],
        ["\\(", "\\)"],
      ],
    },
    svg: {
      fontCache: "global",
    },
  };

  const load = () => {
    const source = mathJaxSource();
    if (!source) {
      rejectReady(new Error("Could not find the MathJax source."));
      return;
    }
    const script = document.createElement("script");
    script.addEventListener("load", () => {
      if (window.MathJax?.version !== "3.2.2") {
        console.error("Sourcebooks expected MathJax 3.2.2.");
      }
    });
    script.addEventListener("error", () => {
      rejectReady(new Error("Could not load MathJax."));
    }, { once: true });
    script.src = source.href;
    document.head.append(script);
  };

  if (typeof window.requestIdleCallback === "function") {
    window.requestIdleCallback(load, { timeout: 2000 });
  } else {
    setTimeout(load, 0);
  }
  return readyPromise;
}

/**
 * Typeset every TeX element under `container` once MathJax is ready.
 * Calls run in order so a fast output update cannot race a previous pass.
 *
 * @param {Element | null} container
 * @returns {Promise<void>}
 */
export function typesetMath(container) {
  if (!container || typeof container.querySelectorAll !== "function") {
    return Promise.resolve();
  }
  if (!container.querySelector(".tex")) return Promise.resolve();
  if (!setupDone) setupMathJax();

  typesetChain = typesetChain
    .then(() => readyPromise)
    .then(() => {
      if (!container.isConnected) return;
      const elements = Array.from(container.querySelectorAll(".tex"))
        .filter((element) => !element.querySelector("mjx-container"));
      if (elements.length === 0) return;
      const mathjax = window.MathJax;
      if (typeof mathjax?.typesetPromise === "function") {
        return mathjax.typesetPromise(elements);
      }
      if (typeof mathjax?.typeset === "function") {
        mathjax.typeset(elements);
      }
    })
    .catch((err) => {
      console.info("MathJax typesetting failed:", err);
    });

  return typesetChain;
}
