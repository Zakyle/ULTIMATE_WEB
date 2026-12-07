/**
 * 校验工具
 * 提供各种数据校验函数
 */

/**
 * 校验标签名称
 * @param {string} name - 标签名称
 * @returns {{valid: boolean, message: string}} 校验结果
 */
export function validateTagName(name) {
  if (!name || name.trim() === '') {
    return { valid: false, message: '标签名称不能为空' }
  }
  
  if (name.trim().length > 20) {
    return { valid: false, message: '标签名称不能超过20个字符' }
  }
  
  return { valid: true, message: '' }
}

