import msgpack from "msgpack-lite";

// Match Pluto.jl's MessagePack extension codes for typed arrays and dates.
const codec = msgpack.createCodec();
const packTypedArray = (value) => new Uint8Array(value.buffer, value.byteOffset, value.byteLength);

codec.addExtPacker(0x11, Int8Array, packTypedArray);
codec.addExtPacker(0x12, Uint8Array, packTypedArray);
codec.addExtPacker(0x13, Int16Array, packTypedArray);
codec.addExtPacker(0x14, Uint16Array, packTypedArray);
codec.addExtPacker(0x15, Int32Array, packTypedArray);
codec.addExtPacker(0x16, Uint32Array, packTypedArray);
codec.addExtPacker(0x17, Float32Array, packTypedArray);
codec.addExtPacker(0x18, Float64Array, packTypedArray);

codec.addExtPacker(0x12, Uint8ClampedArray, packTypedArray);
codec.addExtPacker(0x12, ArrayBuffer, (value) => new Uint8Array(value));
codec.addExtPacker(0x12, DataView, packTypedArray);

codec.addExtPacker(0x0d, Date, (date) => new Uint8Array(new BigInt64Array([BigInt(+date)]).buffer));
codec.addExtUnpacker(0x0d, (bytes) => {
  if ("getBigInt64" in DataView.prototype) {
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const millis = view.getBigInt64(0, true);
    if (millis > BigInt(Number.MAX_SAFE_INTEGER) || millis < BigInt(Number.MIN_SAFE_INTEGER)) {
      return new Date(NaN);
    }
    return new Date(Number(millis));
  }
  return new Date(NaN);
});

// Copy each slice before wrapping so multi-byte typed arrays stay aligned.
codec.addExtUnpacker(0x11, (bytes) => new Int8Array(bytes.slice().buffer));
codec.addExtUnpacker(0x12, (bytes) => new Uint8Array(bytes.slice().buffer));
codec.addExtUnpacker(0x13, (bytes) => new Int16Array(bytes.slice().buffer));
codec.addExtUnpacker(0x14, (bytes) => new Uint16Array(bytes.slice().buffer));
codec.addExtUnpacker(0x15, (bytes) => new Int32Array(bytes.slice().buffer));
codec.addExtUnpacker(0x16, (bytes) => new Uint32Array(bytes.slice().buffer));
codec.addExtUnpacker(0x17, (bytes) => new Float32Array(bytes.slice().buffer));
codec.addExtUnpacker(0x18, (bytes) => new Float64Array(bytes.slice().buffer));

/** @param {any} value */
export function pack(value) {
  return msgpack.encode(value, { codec });
}

/** @param {Uint8Array} bytes */
export function unpack(bytes) {
  return msgpack.decode(bytes, { codec });
}
