// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 Jfishin, 125hz
// Madeira Converter Exception: see LICENSE-EXCEPTION.md
//
// Derived from Jfishin's Madeira Steam client, used in Madeira with the
// author's permission (see docs/STEAM_SIGNIN.md, "Provenance"). The sign-in
// errors are the ones sign-in raises; the connection, library and download
// errors belong to the owned library and downloads (docs/STEAM_LIBRARY.md).
// Transport error policy adapted from kuscholar/iDeck; see docs/STEAM_LIBRARY.md.

import Foundation

/// Errors raised by the Steam sign-in, library and download code.
enum SteamError: LocalizedError, Equatable {
    /// Logon EResults that mean the stored sign-in token itself is unusable:
    /// InvalidPassword, AccessDenied, AccountNotFound, Revoked, Expired,
    /// InvalidSignature.
    static let signInExpiredCodes: Set<UInt32> = [5, 15, 18, 26, 27, 94]

    // Sign-in
    case authenticationFailed(String)
    case invalidCredentials
    case rateLimited
    case accountDisabled
    case rsaKeyFetchFailed
    case qrCodeExpired
    case authSessionExpired
    case protobufError(String)

    // Connection
    case noServersAvailable
    case connectionFailed(String)
    /// Safe transport identity only; no URL, headers or credential-bearing error payload.
    case transportFailed(domain: String, code: Int)
    case connectionTimeout
    case disconnected
    /// The CM refused the logon with this EResult. Lets callers tell a revoked
    /// or expired sign-in from a transient network failure.
    case logonDenied(UInt32)
    case invalidMessage

    // Library
    case appInfoNotFound(UInt32)
    case depotNotFound(UInt32)

    // Content
    case manifestFetchFailed(String)
    case chunkDownloadFailed(String)
    /// A content server answered with this HTTP status.
    case contentHTTP(Int)
    /// Every content server refused a depot's file list (HTTP 401 or 403),
    /// also with fresh authorization and a fresh request code.
    case contentRefused(Int)
    case decryptionFailed(String)
    case decompressionFailed
    /// A downloaded chunk could not be decoded; the value names the encoding
    /// (vzip, vzstd, zip) or its leading bytes.
    case chunkDecodeFailed(String)
    case checksumMismatch
    case depotKeyNotFound(UInt32)
    case insufficientDiskSpace(needed: UInt64, available: UInt64)
    /// The chosen branch is password-protected and Steam did not accept the
    /// kept beta code for it (or none is kept).
    case betaCodeNeeded(String)

    var errorDescription: String? {
        switch self {
        case .authenticationFailed(let reason):
            return reason
        case .invalidCredentials:
            return "账户名或密码不正确。"
        case .rateLimited:
            return "尝试次数过多，请稍后再试。"
        case .accountDisabled:
            return "此 Steam 账户已被停用"
        case .rsaKeyFetchFailed:
            return "无法获取用于加密密码的 RSA 公钥"
        case .qrCodeExpired:
            return "二维码已过期，请重试。"
        case .authSessionExpired:
            return "登录请求已过期，请重新开始。"
        case .protobufError(let detail):
            return "Protocol Buffer 错误：\(detail)"
        case .noServersAvailable:
            return "没有可用的 Steam 服务器。"
        case .connectionFailed(let reason):
            return "连接失败：\(reason)"
        case .transportFailed(let domain, let code):
            if domain == NSURLErrorDomain {
                switch URLError.Code(rawValue: code) {
                case .secureConnectionFailed:
                    return "Steam 无法建立安全连接（\(code)）。请检查网络或 VPN 后重试。"
                case .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                    return "Steam 无法验证服务器证书（\(code)）。请检查设备的日期和网络设置。"
                case .clientCertificateRejected, .clientCertificateRequired:
                    return "Steam 请求或拒绝了客户端证书（\(code)）。请检查网络或 VPN 设置。"
                default: break
                }
            }
            return "Steam 连接失败（\(domain)，\(code)）。"
        case .connectionTimeout:
            return "Steam 未及时响应。请检查网络连接后重试。"
        case .disconnected:
            return "已与 Steam 断开连接。"
        case .logonDenied(let code):
            return SteamError.signInExpiredCodes.contains(code)
                ? "你的 Steam 登录已失效，请重新登录。"
                : "Steam 拒绝了连接（代码 \(code)），请稍后再试。"
        case .invalidMessage:
            return "收到了来自 Steam 的无效消息。"
        case .appInfoNotFound(let appID):
            return "Steam 没有应用 \(appID) 的信息。"
        case .depotNotFound:
            return "Steam 上没有这款游戏的 Windows 版下载。"
        case .manifestFetchFailed(let reason):
            return "无法读取游戏的文件列表：\(reason)"
        case .chunkDownloadFailed(let reason):
            return "下载失败：\(reason)"
        case .contentHTTP(let status):
            return "下载失败：内容服务器返回 HTTP \(status)。"
        case .contentRefused(let status):
            return "即使 Madeira 已向 Steam 重新申请下载权限，Steam 的下载服务器仍不提供这款游戏的文件列表（HTTP \(status)）。请等几分钟后轻点「重试」，已下载的部分会保留。如果问题持续出现，请确认这款游戏仍在你的 Steam 库中，并发送 Madeira 的日志。"
        case .decryptionFailed(let reason):
            return "解密失败：\(reason)"
        case .decompressionFailed:
            return "无法解压下载的数据。"
        case .chunkDecodeFailed(let format):
            return "游戏的部分内容无法解码（\(format)）。请重试，已下载的部分会保留。"
        case .checksumMismatch:
            return "有一个已下载的部分未通过校验。"
        case .depotKeyNotFound:
            return "Steam 不允许此账户下载这款游戏的文件。请确认该账户拥有这款游戏。"
        case .insufficientDiskSpace(let needed, let available):
            return String(format: "可用空间不足：下载需要 %.1f GB，当前可用 %.1f GB。",
                          Double(needed) / 1_000_000_000, Double(available) / 1_000_000_000)
        case .betaCodeNeeded(let branch):
            return "\(branch) 版本需要 Steam 认可的测试版代码。请在「游戏详情 › Steam › 版本」中输入，或选择其他版本。"
        }
    }
}

/// Where a Steam Guard code comes from.
enum SteamGuardType: String, Codable {
    case email = "email"
    case device = "device"          // Steam Mobile Authenticator
}

/// An endpoint/route negotiation failure can be isolated by trying another CM.
/// Explicit trust failures and cancellation must not be hidden by retries.
enum SteamCMTransportPolicy {
    static func canTryAnotherServer(_ error: Error) -> Bool {
        let failure = error as NSError
        guard failure.domain == NSURLErrorDomain else { return false }
        switch URLError.Code(rawValue: failure.code) {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
             .dnsLookupFailed, .secureConnectionFailed: return true
        default: return false
        }
    }
    static func sanitized(_ error: Error) -> SteamError {
        let failure = error as NSError
        let domain = [NSURLErrorDomain, NSPOSIXErrorDomain].contains(failure.domain) ? failure.domain : "other"
        return .transportFailed(domain: domain, code: failure.code)
    }
}
