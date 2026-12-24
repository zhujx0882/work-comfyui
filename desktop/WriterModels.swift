import Foundation

struct WriterModel: Identifiable, Equatable {
    enum Kind:String {case vision="图文", text="纯文字", unknown="能力待确认"}
    let id:String
    let name:String
    let kind:Kind
    static let defaults=[
        Self(id:"deepseek-flash",name:"DeepSeek Flash",kind:.vision),
        Self(id:"deepseek-v4-pro",name:"DeepSeek V4 Pro",kind:.text)
    ]
    static func valid(_ id:String)->Bool {
        !id.lowercased().hasPrefix("sk-") && id.range(of:"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$",options:.regularExpression) != nil
    }
    static func parse(_ data:Data) throws ->[Self] {
        let rows=try obj(data)["data"] as? [Obj] ?? []
        var seen=Set<String>(),result=[Self]()
        for row in rows {
            guard let id=row["id"] as? String,valid(id),!seen.contains(id) else{continue}
            let inputs=row["input_modalities"] as? [String]
            let outputs=row["output_modalities"] as? [String]
            if let inputs,!inputs.contains("text"){continue}
            if let outputs,!outputs.contains("text"){continue}
            let kind:Kind
            if let inputs {
                kind=inputs.contains("image") ? .vision:Set(inputs)==["text"] ? .text:.unknown
            }else{
                kind=defaults.first{$0.id==id}?.kind ?? .unknown
            }
            let raw=(row["name"] as? String ?? "").clean
            let name=raw.count<=96 && !raw.lowercased().contains("sk-") && raw.rangeOfCharacter(from:.controlCharacters)==nil ? raw:""
            result.append(Self(id:id,name:name,kind:kind))
            seen.insert(id)
        }
        guard !result.isEmpty else{throw Issue("没有返回支持文本对话的模型，已保留原列表。")}
        return result
    }
}

extension Client {
    func writerModels() async throws ->[WriterModel] {
        try WriterModel.parse(await data("models"))
    }
}

@MainActor extension Studio {
    var availableWriters:[WriterModel] {writerList ?? WriterModel.defaults}
    var selectedWriter:WriterModel? {availableWriters.first{$0.id==model}}
    var unavailableWriter:Bool {writerList != nil && selectedWriter==nil}
    func checkWriter() throws {
        guard !unavailableWriter,WriterModel.valid(model) else{throw Issue("请到「云端连接 → DeepSeek 写作助手」选择当前可用模型。")}
    }
    // Freeze both settings once for the whole request, including storyboard batches.
    func unifiedWriter() throws -> (client:Client, model:String) {
        try checkWriter()
        return (try Client(deepSeek:key),model)
    }
    func selectWriter(_ id:String) {
        guard availableWriters.contains(where:{$0.id==id}) else{return}
        model=id
        #if !TESTING
        UserDefaults.standard.set(id,forKey:"model")
        #endif
    }
    func refreshWriters() async {
        guard !key.clean.isEmpty,!loadingWriters else{return}
        let token=UUID()
        writerRequest=token
        loadingWriters=true
        writerNotice=""
        defer {if writerRequest==token {loadingWriters=false}}
        do {
            let client=try Client(deepSeek:key)
            let entries=try await client.writerModels()
            guard writerRequest==token else{return}
            writerList=entries
            writerUpdated=Date()
        } catch {
            guard writerRequest==token,!Task.isCancelled else{return}
            writerNotice=(error as? Issue)?.text ?? "模型列表刷新失败，请检查网络后重试。"
        }
    }
}
