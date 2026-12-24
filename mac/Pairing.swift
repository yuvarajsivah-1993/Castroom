import Foundation
import Security
import CryptoKit

// One credential per TV. The first approval requires the on-screen PIN.
// Later sessions prove possession before the sender discloses any media URL.
enum Pairing {
    static func query(_ host:String)->[String:Any]{
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"local.castroom.receiver",kSecAttrAccount as String:host]
    }
    static func forget(_ host:String){SecItemDelete(query(host) as CFDictionary)}
    static func read(_ host:String)->Data?{
        var q=query(host);q[kSecReturnData as String]=true
        var found:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&found)==errSecSuccess else{return nil}
        return found as? Data
    }
    static func store(_ host:String,_ value:Data)throws{
        var q=query(host)
        q[kSecValueData as String]=value
        q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        if SecItemAdd(q as CFDictionary,nil)==errSecDuplicateItem {
            guard SecItemUpdate(query(host) as CFDictionary,[kSecValueData as String:value] as CFDictionary)==errSecSuccess else{throw Failure("Could not update pairing in Keychain.")}
        }
        guard read(host)==value else{throw Failure("Cannot save pairing. Uncheck Remember TV to pair once.")}
    }
    static func line(_ fd:Int32)throws->String{
        var data=Data(),byte:UInt8=0
        while data.count<160 && recv(fd,&byte,1,0)==1 {
            if byte==10{return String(decoding:data,as:UTF8.self)}
            data.append(byte)
        }
        throw Failure("No pairing response. Check the TV address.")
    }
    static func authenticate(_ fd:Int32,host:String,request:String)throws{
        guard let secret=read(host) else{throw Failure("Enter the TV code once to remember this TV.")}
        let key=SymmetricKey(data:secret),nonce=UUID().uuidString
        guard sendData(fd,Data("HELLO \(nonce)\n".utf8)) else{throw Failure("Connection closed")}
        let parts=try line(fd).split(separator:" ")
        guard parts.count==2,let mac=Data(base64Encoded:String(parts[1])),
              HMAC<SHA256>.isValidAuthenticationCode(mac,authenticating:Data("TV \(nonce) \(parts[0])".utf8),using:key)
        else{throw Failure("Pairing changed. Enter the current TV code.")}
        let proof=HMAC<SHA256>.authenticationCode(for:Data("MAC \(nonce) \(parts[0]) \(request)".utf8),using:key)
        guard sendData(fd,Data("\(request) \(Data(proof).base64EncodedString())\n".utf8)) else{throw Failure("Connection closed")}
    }
}
