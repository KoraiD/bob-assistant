import "@testing-library/jest-dom/vitest";

// jsdom has no canvas; a dependency probes it and jsdom prints "Not implemented" errors that can hide real
// ones (code review TEST-07). A canvas without a context is what the probe handles.
HTMLCanvasElement.prototype.getContext = (() => null) as unknown as HTMLCanvasElement["getContext"];
