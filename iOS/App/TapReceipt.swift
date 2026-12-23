import Foundation

/// rr_device_tap returns allocated JSON for *both* success and failure.
/// No raw library messages are persisted or shown to the user.
enum TapReceipt:Equatable,Sendable {
    case accepted,failed,unreadable

    private struct Reply:Decodable {
        let ok:Bool
        let pid:Int32?
        let invalid:Bool?
        let error:String?
    }
    static func consume(_ message:UnsafeMutablePointer<CChar>?,
                        free:(UnsafeMutablePointer<CChar>)->Void)->Self {
        consumeWithPID(message,free:free).0
    }
    static func consumeWithPID(_ message:UnsafeMutablePointer<CChar>?,
                               free:(UnsafeMutablePointer<CChar>)->Void)->(Self,Int32?) {
        guard let message else {return (.unreadable,nil)}
        defer {free(message)}
        let size=strnlen(message,8193)
        guard size>0,size<=8192,
              let reply=try? JSONDecoder().decode(Reply.self,from:Data(bytes:message,count:size)) else {return (.unreadable,nil)}
        guard reply.ok else {return (.failed,nil)}
        guard reply.invalid != true,reply.error == nil else {return (.unreadable,nil)}
        return (.accepted,reply.pid)
    }
    var event:String {
        switch self {
        case .accepted:return "transport-accepted"
        case .failed:return "transport-error"
        case .unreadable:return "transport-unconfirmed"
        }
    }
    func verified(touched:Bool,elapsed:TimeInterval)->Bool {
        self == .accepted && touched && elapsed>=0 && elapsed<6
    }
}
