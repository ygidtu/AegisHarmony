// ArkTS 严格模式 JSON 访问辅助。JSON.parse 结果按 Object 处理，逐层断言为
// Record<string, Object>；类型不符抛 ParseError（调用方决定跳过该条目还是整体失败）。

export class ParseError extends Error {
  constructor(msg: string) {
    super(msg);
    this.name = 'ParseError';
  }
}

export type JsonObject = Record<string, Object | null>;

export function isObject(v: Object | null | undefined): boolean {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

export function asObject(v: Object | null | undefined): JsonObject {
  if (!isObject(v)) {
    throw new ParseError('expected JSON object');
  }
  return v as JsonObject;
}

export function objGet(obj: JsonObject, key: string): Object | null | undefined {
  if (!Object.keys(obj).includes(key)) {
    return undefined;
  }
  return obj[key];
}

export function objHas(obj: JsonObject, key: string): boolean {
  return Object.keys(obj).includes(key);
}

export function getStr(obj: JsonObject, key: string): string {
  const v = objGet(obj, key);
  if (typeof v !== 'string') {
    throw new ParseError(`missing or non-string field: ${key}`);
  }
  return v;
}

export function optStr(obj: JsonObject, key: string, dflt: string): string {
  const v = objGet(obj, key);
  if (v === undefined || v === null) {
    return dflt;
  }
  if (typeof v !== 'string') {
    throw new ParseError(`non-string field: ${key}`);
  }
  return v;
}

export function getInt(obj: JsonObject, key: string): number {
  const v = objGet(obj, key);
  if (typeof v !== 'number' || !Number.isFinite(v)) {
    throw new ParseError(`missing or non-number field: ${key}`);
  }
  return Math.floor(v);
}

export function optInt(obj: JsonObject, key: string, dflt: number): number {
  const v = objGet(obj, key);
  if (v === undefined || v === null) {
    return dflt;
  }
  if (typeof v !== 'number' || !Number.isFinite(v)) {
    throw new ParseError(`non-number field: ${key}`);
  }
  return Math.floor(v);
}

export function getBool(obj: JsonObject, key: string): boolean {
  const v = objGet(obj, key);
  if (typeof v !== 'boolean') {
    throw new ParseError(`missing or non-boolean field: ${key}`);
  }
  return v;
}

export function optBool(obj: JsonObject, key: string, dflt: boolean): boolean {
  const v = objGet(obj, key);
  if (v === undefined || v === null) {
    return dflt;
  }
  if (typeof v !== 'boolean') {
    return dflt;
  }
  return v;
}

export function getArr(obj: JsonObject, key: string): Object[] {
  const v = objGet(obj, key);
  if (!Array.isArray(v)) {
    throw new ParseError(`missing or non-array field: ${key}`);
  }
  return v as Object[];
}

export function parseJson(raw: string): JsonObject {
  const parsed: Object = JSON.parse(raw);
  return asObject(parsed);
}
