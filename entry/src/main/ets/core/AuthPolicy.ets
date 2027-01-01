export function shouldUseStrongAuth(standardTypes: number[], strongTypes: number[]): boolean {
  return standardTypes.length > 0 &&
    standardTypes.every((type: number): boolean => strongTypes.includes(type));
}
