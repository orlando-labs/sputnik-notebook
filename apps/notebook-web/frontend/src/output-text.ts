// The last line ending terminates the output; it does not create a visible row.
// Keep the original event text for copying and export.
export const outputDisplayText = (text: string) => text.replace(/(?:\r\n|\r|\n)$/, '')
