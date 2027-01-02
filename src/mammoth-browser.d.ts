/** mammoth's prebuilt browser bundle (used by the admin Word-file preview; loaded only when a preview opens). */
declare module 'mammoth/mammoth.browser.min.js' {
  const mammoth: { convertToHtml(input: { arrayBuffer: ArrayBuffer }): Promise<{ value: string; messages: unknown[] }> };
  export default mammoth;
}
