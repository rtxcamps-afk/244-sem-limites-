local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

if playerGui:FindFirstChild("TravaGrauVideoGui") then
	playerGui.TravaGrauVideoGui:Destroy()
end

if workspace:FindFirstChild("HologramaRotaGrau") then
	workspace.HologramaRotaGrau:Destroy()
end

if workspace:FindFirstChild("SensorProximidadeChao") then
	workspace.SensorProximidadeChao:Destroy()
end

local CAM_BIND_NAME = "TravaGrauCameraLock"
pcall(function()
	RunService:UnbindFromRenderStep(CAM_BIND_NAME)
end)

local painelAberto = false
local painelLateralAberto = false
local botaoAtivado = false
local botaoFixado = false
local grauTravado = false
local limiteAnguloGrau = nil
local anguloManualDeg = nil
local usarModoManual = false

-- Botão separado para ativar/desativar Controle de Grau lateral (somente velocidade angular segura)
local botaoControleAtivado = false
local controleGrauAtivo = false

-- Controle de RL (grau de frente e de costas / arfagem suave)
local botaoRLAtivado = false
local rlAtivo = false

-- Limite máximo de velocidade (mantém configurado mesmo descendo e montando de novo)
local botaoVelocidadeAtivado = false
local velocidadeTravada = false
local limiteVelocidadeStuds = nil

-- Tirar física dos outros players (evita amigo na garupa empurrar ou fechar câmera em 1ª pessoa)
local semFisicaPlayers = false
local estadosColisaoPlayers = {}

-- Mostrar dinheiro móvel
local mostrarDinheiro = false
local ultimoValorDinheiro = nil

-- Sensor visual no chão quando muito perto de parede ou carro (~50 cm / 1.2 studs)
local sensorProximidadeAtivo = true
local DISTANCIA_MAXIMA_SENSOR = 1.2

-- Opções novas separadas (Perfis, Física, Filtros Sensor, Câmera/Visual)
local PERFIS_GRAU = {
	Rua  = { angulo = 36, fovBoost = 6,  distMult = 1.00 },
	RL   = { angulo = 48, fovBoost = 10, distMult = 0.85 },
	Fuga = { angulo = 32, fovBoost = 12, distMult = 1.45 },
}
local perfilAtivo = "Rua"
local pontoEquilibrioAtivo = true
local corteSuaveAtivo = true
local garupaEstavelAtivo = true

local filtroCarrosAtivo = false
local filtroGuiasAtivo = false
local filtroPessoasAtivo = false
local bordaAlertaAtiva = true
local distanciaDinamicaAtiva = true

local fovGrauAtivo = true
local antiTremorAtivo = true
local fovOriginal = (workspace.CurrentCamera and workspace.CurrentCamera.FieldOfView) or 70
local ultimoCFrameCamera = nil

-- Slider de giro / quebrão (0.0 = bem travado/pesado | 1.0 = bem ligeiro/rápido)
local sensibilidadeGiro = 0.55
local arrastandoSlider = false

-- Estado da Trava de Câmera
local cameraTravada = false
local configCamera = nil
local yawSuaveAtual = nil
local posSuaveAtual = nil

-- Configurações salvas
local configsSalvas = {}
local configSelecionadaIndex = nil
local modoRenomearAtivo = false
local ARQUIVO_CONFIGS = "TravaGrau_ConfigsSalvas.json"

local conexoesAtivas = {}
local scriptEncerrado = false

local function registrarConexao(conn)
	table.insert(conexoesAtivas, conn)
	return conn
end

local function normalizarAngulo(ang)
	return math.atan2(math.sin(ang), math.cos(ang))
end

local function salvarConfigsEmDisco()
	if typeof(writefile) == "function" then
		pcall(function()
			writefile(ARQUIVO_CONFIGS, HttpService:JSONEncode(configsSalvas))
		end)
	end
end

local function carregarConfigsDoDisco()
	if typeof(isfile) == "function" and typeof(readfile) == "function" then
		pcall(function()
			if isfile(ARQUIVO_CONFIGS) then
				local raw = readfile(ARQUIVO_CONFIGS)
				local decodificado = HttpService:JSONDecode(raw)
				if type(decodificado) == "table" then
					configsSalvas = decodificado
				end
			end
		end)
	end
end

carregarConfigsDoDisco()

local function getAssentoMoto()
	local char = player.Character
	if not char then return nil end

	local humanoid = char:FindFirstChildOfClass("Humanoid")
	if not humanoid or not humanoid.SeatPart then return nil end

	return humanoid.SeatPart
end

local function getAncoraPersonagem()
	local char = player.Character
	if not char then return nil end
	return char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("Head")
end

local function getYawDirecao()
	local char = player.Character
	if not char then return 0 end

	local humanoid = char:FindFirstChildOfClass("Humanoid")
	local refPart = (humanoid and humanoid.SeatPart and not humanoid.SeatPart.Anchored) and humanoid.SeatPart
		or char:FindFirstChild("HumanoidRootPart")

	if not refPart then return 0 end

	local look = refPart.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.001 then
		return 0
	end
	return math.atan2(-flatLook.X, -flatLook.Z)
end

local function aplicarFisicaPlayers(desativar)
	for _, outro in ipairs(Players:GetPlayers()) do
		if outro ~= player and outro.Character then
			for _, part in ipairs(outro.Character:GetDescendants()) do
				if part:IsA("BasePart") then
					if desativar then
						if estadosColisaoPlayers[part] == nil then
							estadosColisaoPlayers[part] = {
								CanCollide = part.CanCollide,
								CanTouch = part.CanTouch,
								CanQuery = part.CanQuery,
							}
						end
						part.CanCollide = false
						part.CanTouch = false
						part.CanQuery = false
					else
						local salvo = estadosColisaoPlayers[part]
						if salvo then
							part.CanCollide = salvo.CanCollide
							part.CanTouch = salvo.CanTouch
							part.CanQuery = salvo.CanQuery
							estadosColisaoPlayers[part] = nil
						else
							part.CanCollide = true
							part.CanTouch = true
							part.CanQuery = true
						end
					end
				end
			end
		end
	end
end

local function encontrarStatDinheiro()
	local palavrasChave = { "money", "cash", "dinheiro", "grana", "coins", "coin", "saldo", "bank", "reais", "pts", "points" }

	local leaderstats = player:FindFirstChild("leaderstats")
	if leaderstats then
		for _, item in ipairs(leaderstats:GetChildren()) do
			if item:IsA("IntValue") or item:IsA("NumberValue") then
				local nome = string.lower(item.Name)
				for _, chave in ipairs(palavrasChave) do
					if string.find(nome, chave, 1, true) then
						return item
					end
				end
			end
		end
		for _, item in ipairs(leaderstats:GetChildren()) do
			if item:IsA("IntValue") or item:IsA("NumberValue") then
				return item
			end
		end
	end

	for _, desc in ipairs(player:GetDescendants()) do
		if desc:IsA("IntValue") or desc:IsA("NumberValue") then
			local nome = string.lower(desc.Name)
			for _, chave in ipairs(palavrasChave) do
				if string.find(nome, chave, 1, true) then
					return desc
				end
			end
		end
	end

	return nil
end

local function formatarNumero(valor)
	local num = tonumber(valor) or 0
	local inteiro = math.floor(num + 0.5)
	local sinal = inteiro < 0 and "-" or ""
	local str = tostring(math.abs(inteiro))
	local formatado = str
	while true do
		local novo, k = string.gsub(formatado, "^(-?%d+)(%d%d%d)", "%1.%2")
		formatado = novo
		if k == 0 then break end
	end
	return sinal .. formatado
end

local function ativarCameraTravada()
	local ancora = getAncoraPersonagem()
	local cam = workspace.CurrentCamera
	if not ancora or not cam then return false end

	local focoPos = ancora.Position + Vector3.new(0, 1.5, 0)
	local offsetAtual = cam.CFrame.Position - focoPos
	local distancia = math.clamp(offsetAtual.Magnitude, 3, 35)

	local yawCam = math.atan2(-cam.CFrame.LookVector.X, -cam.CFrame.LookVector.Z)
	local yawRef = getYawDirecao()
	local diferencaYaw = normalizarAngulo(yawCam - yawRef)

	local pitchAtual = math.clamp(
		math.asin(math.clamp(cam.CFrame.LookVector.Y, -0.9, 0.9)),
		math.rad(-40),
		math.rad(40)
	)

	configCamera = {
		distancia = distancia,
		yawOffset = diferencaYaw,
		pitch = pitchAtual,
	}
	yawSuaveAtual = yawRef + diferencaYaw
	posSuaveAtual = cam.CFrame.Position

	cam.CameraType = Enum.CameraType.Scriptable

	RunService:BindToRenderStep(CAM_BIND_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt)
		if scriptEncerrado or not cameraTravada or not configCamera then return end

		local hrp = getAncoraPersonagem()
		local currentCam = workspace.CurrentCamera
		if not hrp or not currentCam then return end

		if currentCam.CameraType ~= Enum.CameraType.Scriptable then
			currentCam.CameraType = Enum.CameraType.Scriptable
		end

		local alvoYaw = getYawDirecao() + configCamera.yawOffset
		local diffYaw = normalizarAngulo(alvoYaw - yawSuaveAtual)
		yawSuaveAtual = yawSuaveAtual + diffYaw * math.clamp(dt * 12, 0, 1)

		local foco = hrp.Position + Vector3.new(0, 1.5, 0)
		local rotacao = CFrame.fromEulerAnglesYXZ(configCamera.pitch, yawSuaveAtual, 0)
		local direcaoFrente = rotacao.LookVector
		local alvoPos = foco - (direcaoFrente * configCamera.distancia)

		posSuaveAtual = posSuaveAtual:Lerp(alvoPos, math.clamp(dt * 20, 0, 1))
		currentCam.CFrame = CFrame.lookAt(posSuaveAtual, foco + direcaoFrente * 6)
	end)

	return true
end

local function desativarCameraTravada()
	cameraTravada = false
	configCamera = nil
	yawSuaveAtual = nil
	posSuaveAtual = nil

	pcall(function()
		RunService:UnbindFromRenderStep(CAM_BIND_NAME)
	end)

	local cam = workspace.CurrentCamera
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		cam.FieldOfView = fovOriginal
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			cam.CameraSubject = hum
		end
	end
end

local function getInputLateral()
	local char = player.Character
	local humanoid = char and char:FindFirstChildOfClass("Humanoid")
	local moveDir = humanoid and humanoid.MoveDirection or Vector3.zero

	local cam = workspace.CurrentCamera
	local lateral = 0

	if cam and moveDir.Magnitude > 0.05 then
		local rightVec = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
		if rightVec.Magnitude > 0.001 then
			rightVec = rightVec.Unit
			local flatMove = Vector3.new(moveDir.X, 0, moveDir.Z)
			if flatMove.Magnitude > 0.001 then
				lateral = math.clamp(flatMove.Unit:Dot(rightVec), -1, 1)
			end
		end
	end

	if math.abs(lateral) < 0.05 then
		if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
			lateral -= 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
			lateral += 1
		end
	end

	return math.clamp(lateral, -1, 1)
end

local function getAnguloEmpinada(seat)
	local look = seat.CFrame.LookVector
	return math.asin(math.clamp(look.Y, -1, 1))
end

local function serializarUDim2(udim)
	return {
		xs = udim.X.Scale,
		xo = udim.X.Offset,
		ys = udim.Y.Scale,
		yo = udim.Y.Offset,
	}
end

local function desserializarUDim2(dados, padrao)
	if type(dados) ~= "table" then return padrao end
	return UDim2.new(
		tonumber(dados.xs) or padrao.X.Scale,
		tonumber(dados.xo) or padrao.X.Offset,
		tonumber(dados.ys) or padrao.Y.Scale,
		tonumber(dados.yo) or padrao.Y.Offset
	)
end

-- Sensor visual no chão (linha + distância apenas quando muito perto de parede ou veículo)
local pastaSensor = Instance.new("Folder")
pastaSensor.Name = "SensorProximidadeChao"
pastaSensor.Parent = workspace

local parteLinha = Instance.new("Part")
parteLinha.Name = "LinhaProximidade"
parteLinha.Anchored = true
parteLinha.CanCollide = false
parteLinha.CanTouch = false
parteLinha.CanQuery = false
parteLinha.Material = Enum.Material.Neon
parteLinha.Color = Color3.fromRGB(255, 70, 70)
parteLinha.Transparency = 0.15
parteLinha.Size = Vector3.new(0.06, 0.04, 1)
parteLinha.Parent = pastaSensor

local parteAlvoChao = Instance.new("Part")
parteAlvoChao.Name = "PontoAlvoChao"
parteAlvoChao.Anchored = true
parteAlvoChao.CanCollide = false
parteAlvoChao.CanTouch = false
parteAlvoChao.CanQuery = false
parteAlvoChao.Shape = Enum.PartType.Cylinder
parteAlvoChao.Material = Enum.Material.Neon
parteAlvoChao.Color = Color3.fromRGB(255, 85, 85)
parteAlvoChao.Transparency = 0.25
parteAlvoChao.Size = Vector3.new(0.04, 0.45, 0.45)
parteAlvoChao.Parent = pastaSensor

local billboardDist = Instance.new("BillboardGui")
billboardDist.Name = "RotuloDistanciaChao"
billboardDist.Size = UDim2.new(0, 110, 0, 28)
billboardDist.StudsOffset = Vector3.new(0, 0.35, 0)
billboardDist.AlwaysOnTop = true
billboardDist.Parent = parteAlvoChao

local lblDistanciaChao = Instance.new("TextLabel")
lblDistanciaChao.Size = UDim2.new(1, 0, 1, 0)
lblDistanciaChao.BackgroundColor3 = Color3.fromRGB(20, 14, 32)
lblDistanciaChao.BackgroundTransparency = 0.2
lblDistanciaChao.TextColor3 = Color3.fromRGB(255, 110, 110)
lblDistanciaChao.Font = Enum.Font.GothamBlack
lblDistanciaChao.TextSize = 11
lblDistanciaChao.Text = "0.5m"
lblDistanciaChao.Parent = billboardDist

local lblDistCorner = Instance.new("UICorner")
lblDistCorner.CornerRadius = UDim.new(0, 6)
lblDistCorner.Parent = lblDistanciaChao

local function esconderSensorChao()
	parteLinha.Transparency = 1
	parteAlvoChao.Transparency = 1
	billboardDist.Enabled = false
end

esconderSensorChao()

local function classificarAlvoSensor(hitInst)
	if not hitInst then return "PAREDE", false, false, false end
	local model = hitInst:FindFirstAncestorOfClass("Model")
	local hum = model and model:FindFirstChildOfClass("Humanoid")
	local nome = string.lower((model and model.Name) or hitInst.Name)

	local ehPessoa = hum ~= nil
	local ehCarro = (model and (model:FindFirstChildOfClass("VehicleSeat") or model:FindFirstChildOfClass("Seat")) ~= nil)
		or string.find(nome, "car", 1, true) ~= nil
		or string.find(nome, "veic", 1, true) ~= nil
		or string.find(nome, "moto", 1, true) ~= nil
		or string.find(nome, "bus", 1, true) ~= nil
		or string.find(nome, "truck", 1, true) ~= nil
	local ehGuia = string.find(nome, "curb", 1, true) ~= nil
		or string.find(nome, "guia", 1, true) ~= nil
		or string.find(nome, "calc", 1, true) ~= nil
		or string.find(nome, "sidewalk", 1, true) ~= nil
		or string.find(nome, "passeio", 1, true) ~= nil

	local tipo = ehPessoa and "PESSOA" or (ehCarro and "CARRO" or (ehGuia and "GUIA" or "PAREDE"))
	return tipo, ehCarro, ehGuia, ehPessoa
end

local function atualizarSensorProximidadeChao()
	if scriptEncerrado or not sensorProximidadeAtivo then
		esconderSensorChao()
		return false
	end

	local ancora = getAncoraPersonagem()
	if not ancora then
		esconderSensorChao()
		return false
	end

	local seat = getAssentoMoto()
	local origemBase = seat and seat.Position or ancora.Position

	local raioEfetivo = DISTANCIA_MAXIMA_SENSOR
	if distanciaDinamicaAtiva then
		local perfil = PERFIS_GRAU[perfilAtivo] or PERFIS_GRAU.Rua
		local velHoriz = Vector3.new(origemBase.X, 0, origemBase.Z)
		local refVel = seat and seat.AssemblyLinearVelocity or ancora.AssemblyLinearVelocity
		local velMag = Vector3.new(refVel.X, 0, refVel.Z).Magnitude
		raioEfetivo = math.clamp((DISTANCIA_MAXIMA_SENSOR * perfil.distMult) + (velMag * 0.03), 0.9, 3.2)
	end

	local paramsChao = RaycastParams.new()
	paramsChao.FilterType = Enum.RaycastFilterType.Exclude
	local ignorar = { pastaSensor }
	if player.Character then
		table.insert(ignorar, player.Character)
	end
	if seat and seat.Parent then
		table.insert(ignorar, seat.Parent)
	end
	paramsChao.FilterDescendantsInstances = ignorar

	local hitChao = workspace:Raycast(origemBase + Vector3.new(0, 1.5, 0), Vector3.new(0, -12, 0), paramsChao)
	local alturaChao = hitChao and hitChao.Position.Y or (origemBase.Y - 2.5)
	local inicioLinha = Vector3.new(origemBase.X, alturaChao + 0.08, origemBase.Z)

	local direcoes = {
		Vector3.new(0, 0, -1),
		Vector3.new(0, 0, 1),
		Vector3.new(-1, 0, 0),
		Vector3.new(1, 0, 0),
		Vector3.new(-0.707, 0, -0.707),
		Vector3.new(0.707, 0, -0.707),
		Vector3.new(-0.707, 0, 0.707),
		Vector3.new(0.707, 0, 0.707),
	}

	local refCFrame = seat and seat.CFrame or ancora.CFrame
	local menorDist = math.huge
	local pontoMaisProximo = nil
	local tipoAlvo = "PAREDE"
	local temFiltro = filtroCarrosAtivo or filtroGuiasAtivo or filtroPessoasAtivo

	for _, dirLocal in ipairs(direcoes) do
		local dirMundo = refCFrame:VectorToWorldSpace(dirLocal)
		local dirHoriz = Vector3.new(dirMundo.X, 0, dirMundo.Z)
		if dirHoriz.Magnitude > 0.001 then
			dirHoriz = dirHoriz.Unit
			local resultado = workspace:Raycast(inicioLinha + Vector3.new(0, 0.35, 0), dirHoriz * raioEfetivo, paramsChao)
			if resultado and resultado.Distance <= raioEfetivo then
				local tipo, ehCarro, ehGuia, ehPessoa = classificarAlvoSensor(resultado.Instance)
				local passaFiltro = (not temFiltro)
					or (filtroCarrosAtivo and ehCarro)
					or (filtroGuiasAtivo and ehGuia)
					or (filtroPessoasAtivo and ehPessoa)

				if passaFiltro and resultado.Distance < menorDist then
					menorDist = resultado.Distance
					pontoMaisProximo = Vector3.new(resultado.Position.X, alturaChao + 0.08, resultado.Position.Z)
					tipoAlvo = tipo
				end
			end
		end
	end

	if pontoMaisProximo and menorDist <= raioEfetivo then
		local distVec = pontoMaisProximo - inicioLinha
		local distMetros = math.max(distVec.Magnitude, 0.05)

		parteLinha.Transparency = 0.1
		parteLinha.Size = Vector3.new(0.06, 0.04, distMetros)
		parteLinha.CFrame = CFrame.lookAt(inicioLinha + distVec * 0.5, pontoMaisProximo)

		parteAlvoChao.Transparency = 0.2
		parteAlvoChao.CFrame = CFrame.new(pontoMaisProximo) * CFrame.Angles(0, 0, math.rad(90))

		billboardDist.Enabled = true
		local cmAprox = math.floor(distMetros * 100 + 0.5)
		lblDistanciaChao.Text = string.format("%s: %dcm", tipoAlvo, cmAprox)
		return true
	else
		esconderSensorChao()
		return false
	end
end

-- Interface com DisplayOrder alto para ficar acima das interfaces da bike
local gui = Instance.new("ScreenGui")
gui.Name = "TravaGrauVideoGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local function encerrarScriptCompletamente()
	if scriptEncerrado then return end
	scriptEncerrado = true

	rlAtivo = false
	controleGrauAtivo = false
	grauTravado = false
	velocidadeTravada = false
	arrastandoSlider = false
	desativarCameraTravada()

	if pastaSensor and pastaSensor.Parent then
		pastaSensor:Destroy()
	end

	if semFisicaPlayers then
		semFisicaPlayers = false
		aplicarFisicaPlayers(false)
	end

	for _, conn in ipairs(conexoesAtivas) do
		pcall(function()
			conn:Disconnect()
		end)
	end
	table.clear(conexoesAtivas)

	if gui and gui.Parent then
		gui:Destroy()
	end
end

registrarConexao(gui.Destroying:Connect(function()
	encerrarScriptCompletamente()
end))

-- 1) Bolinha flutuante no canto esquerdo
local bolinha = Instance.new("ImageButton")
bolinha.Name = "BolinhaFlutuante"
bolinha.Size = UDim2.new(0, 46, 0, 46)
bolinha.Position = UDim2.new(0.06, 0, 0.56, 0)
bolinha.BackgroundColor3 = Color3.fromRGB(28, 16, 48)
bolinha.BorderSizePixel = 0
bolinha.ZIndex = 50
bolinha.Active = true
bolinha.Draggable = true
bolinha.Parent = gui

local bolinhaCorner = Instance.new("UICorner")
bolinhaCorner.CornerRadius = UDim.new(1, 0)
bolinhaCorner.Parent = bolinha

local bolinhaStroke = Instance.new("UIStroke")
bolinhaStroke.Color = Color3.fromRGB(155, 75, 255)
bolinhaStroke.Thickness = 2.5
bolinhaStroke.Parent = bolinha

local bolinhaTexto = Instance.new("TextLabel")
bolinhaTexto.Size = UDim2.new(1, 0, 1, 0)
bolinhaTexto.BackgroundTransparency = 1
bolinhaTexto.ZIndex = 51
bolinhaTexto.Text = "G"
bolinhaTexto.TextColor3 = Color3.fromRGB(255, 255, 255)
bolinhaTexto.Font = Enum.Font.GothamBlack
bolinhaTexto.TextSize = 19
bolinhaTexto.Parent = bolinha

-- 2) Painel principal (com rolagem suave para manter tudo separado e organizado)
local painel = Instance.new("Frame")
painel.Name = "PainelPrincipal"
painel.Size = UDim2.new(0, 264, 0, 468)
painel.Position = UDim2.new(0.5, -132, 0.5, -234)
painel.BackgroundColor3 = Color3.fromRGB(20, 14, 32)
painel.BorderSizePixel = 0
painel.ZIndex = 60
painel.Visible = false
painel.Active = true
painel.Draggable = true
painel.Parent = gui

local painelCorner = Instance.new("UICorner")
painelCorner.CornerRadius = UDim.new(0, 12)
painelCorner.Parent = painel

local painelStroke = Instance.new("UIStroke")
painelStroke.Color = Color3.fromRGB(145, 65, 255)
painelStroke.Thickness = 2
painelStroke.Parent = painel

-- Setinha lateral para abrir/fechar painel de configurações salvas
local btnSetinhaLateral = Instance.new("TextButton")
btnSetinhaLateral.Name = "BotaoSetinhaLateral"
btnSetinhaLateral.Size = UDim2.new(0, 24, 0, 54)
btnSetinhaLateral.Position = UDim2.new(1, 2, 0.5, -27)
btnSetinhaLateral.BackgroundColor3 = Color3.fromRGB(36, 22, 62)
btnSetinhaLateral.ZIndex = 62
btnSetinhaLateral.Text = "▶"
btnSetinhaLateral.TextColor3 = Color3.fromRGB(230, 200, 255)
btnSetinhaLateral.Font = Enum.Font.GothamBlack
btnSetinhaLateral.TextSize = 14
btnSetinhaLateral.Parent = painel

local setaCorner = Instance.new("UICorner")
setaCorner.CornerRadius = UDim.new(0, 8)
setaCorner.Parent = btnSetinhaLateral

local setaStroke = Instance.new("UIStroke")
setaStroke.Color = Color3.fromRGB(145, 65, 255)
setaStroke.Thickness = 1.5
setaStroke.Parent = btnSetinhaLateral

-- Painel lateral de Configurações Salvas
local painelLateral = Instance.new("Frame")
painelLateral.Name = "PainelConfigsLateral"
painelLateral.Size = UDim2.new(0, 212, 0, 468)
painelLateral.Position = UDim2.new(1, 30, 0, 0)
painelLateral.BackgroundColor3 = Color3.fromRGB(22, 15, 36)
painelLateral.BorderSizePixel = 0
painelLateral.ZIndex = 61
painelLateral.Visible = false
painelLateral.Active = true
painelLateral.Parent = painel

local latCorner = Instance.new("UICorner")
latCorner.CornerRadius = UDim.new(0, 12)
latCorner.Parent = painelLateral

local latStroke = Instance.new("UIStroke")
latStroke.Color = Color3.fromRGB(145, 65, 255)
latStroke.Thickness = 2
latStroke.Parent = painelLateral

local lblLatTitulo = Instance.new("TextLabel")
lblLatTitulo.Size = UDim2.new(1, -12, 0, 20)
lblLatTitulo.Position = UDim2.new(0, 6, 0, 6)
lblLatTitulo.BackgroundTransparency = 1
lblLatTitulo.ZIndex = 62
lblLatTitulo.Text = "CONFIGURAÇÕES"
lblLatTitulo.TextColor3 = Color3.fromRGB(255, 255, 255)
lblLatTitulo.Font = Enum.Font.GothamBlack
lblLatTitulo.TextSize = 12
lblLatTitulo.Parent = painelLateral

local btnSalvarConfig = Instance.new("TextButton")
btnSalvarConfig.Size = UDim2.new(0.90, 0, 0, 26)
btnSalvarConfig.Position = UDim2.new(0.05, 0, 0, 30)
btnSalvarConfig.BackgroundColor3 = Color3.fromRGB(115, 45, 235)
btnSalvarConfig.ZIndex = 62
btnSalvarConfig.Text = "SALVAR CONFIGURAÇÃO"
btnSalvarConfig.TextColor3 = Color3.fromRGB(255, 255, 255)
btnSalvarConfig.Font = Enum.Font.GothamBold
btnSalvarConfig.TextSize = 10
btnSalvarConfig.Parent = painelLateral

local salCorner = Instance.new("UICorner")
salCorner.CornerRadius = UDim.new(0, 7)
salCorner.Parent = btnSalvarConfig

local inputNomeConfig = Instance.new("TextBox")
inputNomeConfig.Name = "InputNomeConfig"
inputNomeConfig.Size = UDim2.new(0.90, 0, 0, 24)
inputNomeConfig.Position = UDim2.new(0.05, 0, 0, 60)
inputNomeConfig.BackgroundColor3 = Color3.fromRGB(35, 25, 58)
inputNomeConfig.ZIndex = 62
inputNomeConfig.Text = ""
inputNomeConfig.PlaceholderText = "Ex: Configuração 1"
inputNomeConfig.PlaceholderColor3 = Color3.fromRGB(145, 130, 180)
inputNomeConfig.TextColor3 = Color3.fromRGB(255, 255, 255)
inputNomeConfig.Font = Enum.Font.GothamBold
inputNomeConfig.TextSize = 10
inputNomeConfig.ClearTextOnFocus = false
inputNomeConfig.Visible = false
inputNomeConfig.Parent = painelLateral

local nomeCorner = Instance.new("UICorner")
nomeCorner.CornerRadius = UDim.new(0, 6)
nomeCorner.Parent = inputNomeConfig

local nomeStroke = Instance.new("UIStroke")
nomeStroke.Color = Color3.fromRGB(145, 65, 255)
nomeStroke.Thickness = 1.4
nomeStroke.Parent = inputNomeConfig

local listaConfigs = Instance.new("ScrollingFrame")
listaConfigs.Name = "ListaConfigs"
listaConfigs.Size = UDim2.new(0.90, 0, 0, 300)
listaConfigs.Position = UDim2.new(0.05, 0, 0, 89)
listaConfigs.BackgroundColor3 = Color3.fromRGB(16, 11, 26)
listaConfigs.BorderSizePixel = 0
listaConfigs.ZIndex = 62
listaConfigs.ScrollBarThickness = 4
listaConfigs.CanvasSize = UDim2.new(0, 0, 0, 0)
listaConfigs.Parent = painelLateral

local listaCorner = Instance.new("UICorner")
listaCorner.CornerRadius = UDim.new(0, 8)
listaCorner.Parent = listaConfigs

local listaLayout = Instance.new("UIListLayout")
listaLayout.Padding = UDim.new(0, 4)
listaLayout.Parent = listaConfigs

local btnAplicarConfig = Instance.new("TextButton")
btnAplicarConfig.Size = UDim2.new(0.90, 0, 0, 24)
btnAplicarConfig.Position = UDim2.new(0.05, 0, 0, 396)
btnAplicarConfig.BackgroundColor3 = Color3.fromRGB(35, 165, 90)
btnAplicarConfig.ZIndex = 62
btnAplicarConfig.Text = "APLICAR"
btnAplicarConfig.TextColor3 = Color3.fromRGB(255, 255, 255)
btnAplicarConfig.Font = Enum.Font.GothamBlack
btnAplicarConfig.TextSize = 10
btnAplicarConfig.Parent = painelLateral

local aplCorner = Instance.new("UICorner")
aplCorner.CornerRadius = UDim.new(0, 6)
aplCorner.Parent = btnAplicarConfig

local btnRenomearConfig = Instance.new("TextButton")
btnRenomearConfig.Size = UDim2.new(0.435, 0, 0, 22)
btnRenomearConfig.Position = UDim2.new(0.05, 0, 0, 426)
btnRenomearConfig.BackgroundColor3 = Color3.fromRGB(65, 42, 115)
btnRenomearConfig.ZIndex = 62
btnRenomearConfig.Text = "RENOMEAR"
btnRenomearConfig.TextColor3 = Color3.fromRGB(255, 255, 255)
btnRenomearConfig.Font = Enum.Font.GothamBold
btnRenomearConfig.TextSize = 9
btnRenomearConfig.Parent = painelLateral

local renCorner = Instance.new("UICorner")
renCorner.CornerRadius = UDim.new(0, 6)
renCorner.Parent = btnRenomearConfig

local btnApagarConfig = Instance.new("TextButton")
btnApagarConfig.Size = UDim2.new(0.435, 0, 0, 22)
btnApagarConfig.Position = UDim2.new(0.515, 0, 0, 426)
btnApagarConfig.BackgroundColor3 = Color3.fromRGB(165, 42, 65)
btnApagarConfig.ZIndex = 62
btnApagarConfig.Text = "APAGAR"
btnApagarConfig.TextColor3 = Color3.fromRGB(255, 255, 255)
btnApagarConfig.Font = Enum.Font.GothamBold
btnApagarConfig.TextSize = 9
btnApagarConfig.Parent = painelLateral

local apaCorner = Instance.new("UICorner")
apaCorner.CornerRadius = UDim.new(0, 6)
apaCorner.Parent = btnApagarConfig

local lblTitulo = Instance.new("TextLabel")
lblTitulo.Size = UDim2.new(1, -16, 0, 22)
lblTitulo.Position = UDim2.new(0, 8, 0, 6)
lblTitulo.BackgroundTransparency = 1
lblTitulo.ZIndex = 62
lblTitulo.Text = "TRAVA DE GRAU"
lblTitulo.TextColor3 = Color3.fromRGB(255, 255, 255)
lblTitulo.Font = Enum.Font.GothamBlack
lblTitulo.TextSize = 15
lblTitulo.Parent = painel

-- Barra de perfis rápida (separada no topo)
local barraPerfis = Instance.new("Frame")
barraPerfis.Size = UDim2.new(0.90, 0, 0, 22)
barraPerfis.Position = UDim2.new(0.05, 0, 0, 29)
barraPerfis.BackgroundTransparency = 1
barraPerfis.ZIndex = 62
barraPerfis.Parent = painel

local perfisLayout = Instance.new("UIListLayout")
perfisLayout.FillDirection = Enum.FillDirection.Horizontal
perfisLayout.Padding = UDim.new(0, 4)
perfisLayout.Parent = barraPerfis

local botoesPerfil = {}
for _, nomePerfil in ipairs({ "Rua", "RL", "Fuga" }) do
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1 / 3, -3, 1, 0)
	b.BackgroundColor3 = Color3.fromRGB(42, 30, 68)
	b.ZIndex = 62
	b.Text = nomePerfil
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 10
	b.Parent = barraPerfis
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
	botoesPerfil[nomePerfil] = b
end

-- Área rolável com seções separadas
local scrollPainel = Instance.new("ScrollingFrame")
scrollPainel.Size = UDim2.new(0.92, 0, 0, 372)
scrollPainel.Position = UDim2.new(0.04, 0, 0, 56)
scrollPainel.BackgroundTransparency = 1
scrollPainel.BorderSizePixel = 0
scrollPainel.ScrollBarThickness = 3
scrollPainel.CanvasSize = UDim2.new(0, 0, 0, 0)
scrollPainel.AutomaticCanvasSize = Enum.AutomaticSize.Y
scrollPainel.ZIndex = 61
scrollPainel.Parent = painel

local scrollLayout = Instance.new("UIListLayout")
scrollLayout.Padding = UDim.new(0, 4)
scrollLayout.Parent = scrollPainel

local function criarSecao(texto)
	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -4, 0, 16)
	lbl.BackgroundTransparency = 1
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 62
	lbl.Text = texto
	lbl.TextColor3 = Color3.fromRGB(165, 235, 195)
	lbl.Font = Enum.Font.GothamBlack
	lbl.TextSize = 9
	lbl.Parent = scrollPainel
end

local function criarBotaoSecao(texto, cor)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, -4, 0, 26)
	btn.BackgroundColor3 = cor or Color3.fromRGB(105, 42, 215)
	btn.ZIndex = 62
	btn.Text = texto
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 10
	btn.Parent = scrollPainel
	Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 8)
	return btn
end

criarSecao("BOTÕES & CONTROLES")
local btnAtivarBotao = criarBotaoSecao("ATIVAR BOTÃO: OFF", Color3.fromRGB(115, 45, 235))
local btnAtivarControle = criarBotaoSecao("BOTÃO CONTROLE: OFF", Color3.fromRGB(105, 42, 215))
local btnAtivarRL = criarBotaoSecao("BOTÃO RL: OFF", Color3.fromRGB(100, 40, 205))
local btnAtivarVelocidade = criarBotaoSecao("BOTÃO VELOCIDADE: OFF", Color3.fromRGB(95, 40, 195))
local btnFixarBotao = criarBotaoSecao("FIXAR BOTÃO: NÃO", Color3.fromRGB(45, 34, 70))

criarSecao("FÍSICA & GRAU")
local btnPontoEquilibrio = criarBotaoSecao("PONTO EQUILÍBRIO: ON", Color3.fromRGB(35, 165, 90))
local btnCorteSuave = criarBotaoSecao("CORTE SUAVE: ON", Color3.fromRGB(35, 165, 90))
local btnGarupaEstavel = criarBotaoSecao("GARUPA ESTÁVEL: ON", Color3.fromRGB(35, 165, 90))

criarSecao("SENSOR & FILTROS")
local btnFiltroCarros = criarBotaoSecao("FILTRO CARROS: OFF", Color3.fromRGB(45, 34, 70))
local btnFiltroGuias = criarBotaoSecao("FILTRO GUIAS: OFF", Color3.fromRGB(45, 34, 70))
local btnFiltroPessoas = criarBotaoSecao("FILTRO PESSOAS: OFF", Color3.fromRGB(45, 34, 70))
local btnBordaAlerta = criarBotaoSecao("BORDA ALERTA: ON", Color3.fromRGB(35, 165, 90))
local btnDistanciaDinamica = criarBotaoSecao("DISTÂNCIA DINÂMICA: ON", Color3.fromRGB(35, 165, 90))

criarSecao("CÂMERA, VISUAL & EXTRA")
local btnTravarCamera = criarBotaoSecao("TRAVAR CÂMERA: OFF", Color3.fromRGB(65, 35, 120))
local btnFovGrau = criarBotaoSecao("FOV GRAU: ON", Color3.fromRGB(35, 165, 90))
local btnAntiTremor = criarBotaoSecao("ANTI-TREMOR: ON", Color3.fromRGB(35, 165, 90))
local btnFisicaPlayers = criarBotaoSecao("FÍSICA PLAYERS: ON", Color3.fromRGB(58, 38, 105))
local btnMostrarDinheiro = criarBotaoSecao("MOSTRAR DINHEIRO: OFF", Color3.fromRGB(50, 42, 75))

local linhaManual = Instance.new("Frame")
linhaManual.Size = UDim2.new(1, -4, 0, 26)
linhaManual.BackgroundTransparency = 1
linhaManual.ZIndex = 62
linhaManual.Parent = scrollPainel

local lblGrauManual = Instance.new("TextLabel")
lblGrauManual.Size = UDim2.new(0.62, 0, 1, 0)
lblGrauManual.BackgroundTransparency = 1
lblGrauManual.ZIndex = 62
lblGrauManual.TextXAlignment = Enum.TextXAlignment.Left
lblGrauManual.Text = "GRAU MANUAL (AUTO):"
lblGrauManual.TextColor3 = Color3.fromRGB(220, 205, 255)
lblGrauManual.Font = Enum.Font.GothamBold
lblGrauManual.TextSize = 10
lblGrauManual.Parent = linhaManual

local inputGrau = Instance.new("TextBox")
inputGrau.Name = "InputGrauManual"
inputGrau.Size = UDim2.new(0.34, 0, 1, 0)
inputGrau.Position = UDim2.new(0.66, 0, 0, 0)
inputGrau.BackgroundColor3 = Color3.fromRGB(35, 25, 58)
inputGrau.ZIndex = 62
inputGrau.Text = ""
inputGrau.PlaceholderText = "Ex: 48"
inputGrau.PlaceholderColor3 = Color3.fromRGB(145, 130, 180)
inputGrau.TextColor3 = Color3.fromRGB(255, 255, 255)
inputGrau.Font = Enum.Font.GothamBlack
inputGrau.TextSize = 12
inputGrau.ClearTextOnFocus = false
inputGrau.Parent = linhaManual
Instance.new("UICorner", inputGrau).CornerRadius = UDim.new(0, 6)

local inputStroke = Instance.new("UIStroke")
inputStroke.Color = Color3.fromRGB(130, 75, 235)
inputStroke.Thickness = 1.5
inputStroke.Parent = inputGrau

local boxSlider = Instance.new("Frame")
boxSlider.Size = UDim2.new(1, -4, 0, 68)
boxSlider.BackgroundTransparency = 1
boxSlider.ZIndex = 62
boxSlider.Parent = scrollPainel

local lblSlider = Instance.new("TextLabel")
lblSlider.Size = UDim2.new(1, 0, 0, 16)
lblSlider.Position = UDim2.new(0, 0, 0, 2)
lblSlider.BackgroundTransparency = 1
lblSlider.ZIndex = 62
lblSlider.TextXAlignment = Enum.TextXAlignment.Left
lblSlider.Text = "GIRO / QUEBRÃO: 55%"
lblSlider.TextColor3 = Color3.fromRGB(225, 210, 255)
lblSlider.Font = Enum.Font.GothamBold
lblSlider.TextSize = 11
lblSlider.Parent = boxSlider

local lblDicaSlider = Instance.new("TextLabel")
lblDicaSlider.Size = UDim2.new(1, 0, 0, 14)
lblDicaSlider.Position = UDim2.new(0, 0, 0, 18)
lblDicaSlider.BackgroundTransparency = 1
lblDicaSlider.ZIndex = 62
lblDicaSlider.TextXAlignment = Enum.TextXAlignment.Left
lblDicaSlider.Text = "Menos = travado  |  Mais = ligeiro"
lblDicaSlider.TextColor3 = Color3.fromRGB(155, 138, 190)
lblDicaSlider.Font = Enum.Font.GothamMedium
lblDicaSlider.TextSize = 10
lblDicaSlider.Parent = boxSlider

local sliderTrilha = Instance.new("Frame")
sliderTrilha.Name = "SliderTrilha"
sliderTrilha.Size = UDim2.new(1, 0, 0, 14)
sliderTrilha.Position = UDim2.new(0, 0, 0, 35)
sliderTrilha.BackgroundColor3 = Color3.fromRGB(42, 30, 68)
sliderTrilha.BorderSizePixel = 0
sliderTrilha.ZIndex = 62
sliderTrilha.Active = true
sliderTrilha.Parent = boxSlider
Instance.new("UICorner", sliderTrilha).CornerRadius = UDim.new(1, 0)

local sliderPreenchido = Instance.new("Frame")
sliderPreenchido.Size = UDim2.new(sensibilidadeGiro, 0, 1, 0)
sliderPreenchido.BackgroundColor3 = Color3.fromRGB(145, 65, 255)
sliderPreenchido.BorderSizePixel = 0
sliderPreenchido.ZIndex = 63
sliderPreenchido.Parent = sliderTrilha
Instance.new("UICorner", sliderPreenchido).CornerRadius = UDim.new(1, 0)

local sliderKnob = Instance.new("TextButton")
sliderKnob.Size = UDim2.new(0, 20, 0, 20)
sliderKnob.Position = UDim2.new(sensibilidadeGiro, -10, 0.5, -10)
sliderKnob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
sliderKnob.ZIndex = 64
sliderKnob.Text = ""
sliderKnob.AutoButtonColor = false
sliderKnob.Parent = sliderTrilha
Instance.new("UICorner", sliderKnob).CornerRadius = UDim.new(1, 0)

local knobStroke = Instance.new("UIStroke")
knobStroke.Color = Color3.fromRGB(155, 75, 255)
knobStroke.Thickness = 2
knobStroke.Parent = sliderKnob

local lblStatusGiro = Instance.new("TextLabel")
lblStatusGiro.Size = UDim2.new(1, 0, 0, 16)
lblStatusGiro.Position = UDim2.new(0, 0, 0, 52)
lblStatusGiro.BackgroundTransparency = 1
lblStatusGiro.ZIndex = 62
lblStatusGiro.Text = "Modo: Ligeiro / Quebrão"
lblStatusGiro.TextColor3 = Color3.fromRGB(120, 240, 170)
lblStatusGiro.Font = Enum.Font.GothamBold
lblStatusGiro.TextSize = 10
lblStatusGiro.Parent = boxSlider

local btnDesligarScript = Instance.new("TextButton")
btnDesligarScript.Name = "BotaoDesligarScript"
btnDesligarScript.Size = UDim2.new(0.92, 0, 0, 28)
btnDesligarScript.Position = UDim2.new(0.04, 0, 1, -34)
btnDesligarScript.BackgroundColor3 = Color3.fromRGB(165, 38, 62)
btnDesligarScript.ZIndex = 62
btnDesligarScript.Text = "DESLIGAR / SAIR"
btnDesligarScript.TextColor3 = Color3.fromRGB(255, 255, 255)
btnDesligarScript.Font = Enum.Font.GothamBlack
btnDesligarScript.TextSize = 11
btnDesligarScript.Parent = painel
Instance.new("UICorner", btnDesligarScript).CornerRadius = UDim.new(0, 8)

-- 3) Botão flutuante de ação (TRAVAR GRAU / DESTRAVAR)
local btnAcao = Instance.new("TextButton")
btnAcao.Name = "BotaoTravarGrau"
btnAcao.Size = UDim2.new(0, 150, 0, 42)
btnAcao.Position = UDim2.new(0.75, 0, 0.14, 0)
btnAcao.BackgroundColor3 = Color3.fromRGB(120, 45, 240)
btnAcao.ZIndex = 52
btnAcao.Text = "TRAVAR GRAU"
btnAcao.TextColor3 = Color3.fromRGB(255, 255, 255)
btnAcao.Font = Enum.Font.GothamBlack
btnAcao.TextSize = 12
btnAcao.Visible = false
btnAcao.Active = true
btnAcao.Draggable = true
btnAcao.Parent = gui
Instance.new("UICorner", btnAcao).CornerRadius = UDim.new(0, 10)

local acaoStroke = Instance.new("UIStroke")
acaoStroke.Color = Color3.fromRGB(205, 165, 255)
acaoStroke.Thickness = 1.5
acaoStroke.Parent = btnAcao

-- 3b) Botão flutuante separado: CONTROLE GRAU
local btnControleAcao = Instance.new("TextButton")
btnControleAcao.Name = "BotaoControleGrau"
btnControleAcao.Size = UDim2.new(0, 150, 0, 42)
btnControleAcao.Position = UDim2.new(0.75, 0, 0.22, 0)
btnControleAcao.BackgroundColor3 = Color3.fromRGB(105, 42, 215)
btnControleAcao.ZIndex = 52
btnControleAcao.Text = "CONTROLE GRAU: OFF"
btnControleAcao.TextColor3 = Color3.fromRGB(255, 255, 255)
btnControleAcao.Font = Enum.Font.GothamBlack
btnControleAcao.TextSize = 11
btnControleAcao.Visible = false
btnControleAcao.Active = true
btnControleAcao.Draggable = true
btnControleAcao.Parent = gui
Instance.new("UICorner", btnControleAcao).CornerRadius = UDim.new(0, 10)

local ctrlAcaoStroke = Instance.new("UIStroke")
ctrlAcaoStroke.Color = Color3.fromRGB(205, 165, 255)
ctrlAcaoStroke.Thickness = 1.5
ctrlAcaoStroke.Parent = btnControleAcao

-- 3c) Botão flutuante separado: CONTROLE DE RL (frente e costas)
local btnRLAcao = Instance.new("TextButton")
btnRLAcao.Name = "BotaoControleRL"
btnRLAcao.Size = UDim2.new(0, 150, 0, 42)
btnRLAcao.Position = UDim2.new(0.75, 0, 0.30, 0)
btnRLAcao.BackgroundColor3 = Color3.fromRGB(100, 40, 205)
btnRLAcao.ZIndex = 52
btnRLAcao.Text = "RL: OFF"
btnRLAcao.TextColor3 = Color3.fromRGB(255, 255, 255)
btnRLAcao.Font = Enum.Font.GothamBlack
btnRLAcao.TextSize = 12
btnRLAcao.Visible = false
btnRLAcao.Active = true
btnRLAcao.Draggable = true
btnRLAcao.Parent = gui
Instance.new("UICorner", btnRLAcao).CornerRadius = UDim.new(0, 10)

local rlAcaoStroke = Instance.new("UIStroke")
rlAcaoStroke.Color = Color3.fromRGB(205, 165, 255)
rlAcaoStroke.Thickness = 1.5
rlAcaoStroke.Parent = btnRLAcao

-- 3d) Botão flutuante de limite de velocidade (LIMITAR VEL. / TETO VEL)
local btnVelocidadeAcao = Instance.new("TextButton")
btnVelocidadeAcao.Name = "BotaoTravarVelocidade"
btnVelocidadeAcao.Size = UDim2.new(0, 150, 0, 42)
btnVelocidadeAcao.Position = UDim2.new(0.75, 0, 0.38, 0)
btnVelocidadeAcao.BackgroundColor3 = Color3.fromRGB(120, 45, 240)
btnVelocidadeAcao.ZIndex = 52
btnVelocidadeAcao.Text = "LIMITAR VEL."
btnVelocidadeAcao.TextColor3 = Color3.fromRGB(255, 255, 255)
btnVelocidadeAcao.Font = Enum.Font.GothamBlack
btnVelocidadeAcao.TextSize = 12
btnVelocidadeAcao.Visible = false
btnVelocidadeAcao.Active = true
btnVelocidadeAcao.Draggable = true
btnVelocidadeAcao.Parent = gui
Instance.new("UICorner", btnVelocidadeAcao).CornerRadius = UDim.new(0, 10)

local velAcaoStroke = Instance.new("UIStroke")
velAcaoStroke.Color = Color3.fromRGB(205, 165, 255)
velAcaoStroke.Thickness = 1.5
velAcaoStroke.Parent = btnVelocidadeAcao

-- 4) Notificador móvel de dinheiro
local caixaDinheiro = Instance.new("Frame")
caixaDinheiro.Name = "NotificadorDinheiroMovel"
caixaDinheiro.Size = UDim2.new(0, 172, 0, 52)
caixaDinheiro.Position = UDim2.new(0.72, 0, 0.47, 0)
caixaDinheiro.BackgroundColor3 = Color3.fromRGB(22, 16, 36)
caixaDinheiro.BackgroundTransparency = 0.08
caixaDinheiro.BorderSizePixel = 0
caixaDinheiro.ZIndex = 52
caixaDinheiro.Visible = false
caixaDinheiro.Active = true
caixaDinheiro.Draggable = true
caixaDinheiro.Parent = gui
Instance.new("UICorner", caixaDinheiro).CornerRadius = UDim.new(0, 10)

local dinheiroStroke = Instance.new("UIStroke")
dinheiroStroke.Color = Color3.fromRGB(65, 215, 125)
dinheiroStroke.Thickness = 1.8
dinheiroStroke.Parent = caixaDinheiro

local lblDinheiroTitulo = Instance.new("TextLabel")
lblDinheiroTitulo.Size = UDim2.new(1, -12, 0, 16)
lblDinheiroTitulo.Position = UDim2.new(0, 6, 0, 4)
lblDinheiroTitulo.BackgroundTransparency = 1
lblDinheiroTitulo.ZIndex = 53
lblDinheiroTitulo.TextXAlignment = Enum.TextXAlignment.Left
lblDinheiroTitulo.Text = "DINHEIRO (ARRASTAR)"
lblDinheiroTitulo.TextColor3 = Color3.fromRGB(150, 235, 180)
lblDinheiroTitulo.Font = Enum.Font.GothamBold
lblDinheiroTitulo.TextSize = 9
lblDinheiroTitulo.Parent = caixaDinheiro

local lblDinheiroValor = Instance.new("TextLabel")
lblDinheiroValor.Size = UDim2.new(1, -12, 0, 26)
lblDinheiroValor.Position = UDim2.new(0, 6, 0, 20)
lblDinheiroValor.BackgroundTransparency = 1
lblDinheiroValor.ZIndex = 53
lblDinheiroValor.TextXAlignment = Enum.TextXAlignment.Left
lblDinheiroValor.Text = "R$ 0"
lblDinheiroValor.TextColor3 = Color3.fromRGB(115, 255, 160)
lblDinheiroValor.Font = Enum.Font.GothamBlack
lblDinheiroValor.TextSize = 15
lblDinheiroValor.Parent = caixaDinheiro

local function atualizarEstadoBotaoAcao()
	if not botaoAtivado then
		btnAcao.Visible = false
		return
	end

	btnAcao.Visible = true
	local seat = getAssentoMoto()

	if not seat then
		btnAcao.Text = "ENTRE NA MOTO!"
		btnAcao.BackgroundColor3 = Color3.fromRGB(105, 40, 210)
	elseif grauTravado and limiteAnguloGrau then
		local graus = math.floor(math.deg(limiteAnguloGrau) + 0.5)
		btnAcao.Text = "DESTRAVAR (" .. graus .. "°)"
		btnAcao.BackgroundColor3 = Color3.fromRGB(35, 175, 95)
	else
		if anguloManualDeg then
			btnAcao.Text = "TRAVAR (" .. math.floor(anguloManualDeg + 0.5) .. "°)"
		else
			btnAcao.Text = "TRAVAR GRAU"
		end
		btnAcao.BackgroundColor3 = Color3.fromRGB(120, 45, 240)
	end
end

local function atualizarEstadoBotaoControle()
	if not botaoControleAtivado then
		btnControleAcao.Visible = false
		return
	end

	btnControleAcao.Visible = true
	if controleGrauAtivo then
		btnControleAcao.Text = "CONTROLE GRAU: ON"
		btnControleAcao.BackgroundColor3 = Color3.fromRGB(35, 175, 95)
	else
		btnControleAcao.Text = "CONTROLE GRAU: OFF"
		btnControleAcao.BackgroundColor3 = Color3.fromRGB(105, 42, 215)
	end
end

local function atualizarEstadoBotaoRL()
	if not botaoRLAtivado then
		btnRLAcao.Visible = false
		return
	end

	btnRLAcao.Visible = true
	if rlAtivo then
		btnRLAcao.Text = "RL: ON"
		btnRLAcao.BackgroundColor3 = Color3.fromRGB(35, 175, 95)
	else
		btnRLAcao.Text = "RL: OFF"
		btnRLAcao.BackgroundColor3 = Color3.fromRGB(100, 40, 205)
	end
end

local function atualizarEstadoBotaoVelocidade()
	if not botaoVelocidadeAtivado then
		btnVelocidadeAcao.Visible = false
		return
	end

	btnVelocidadeAcao.Visible = true
	local seat = getAssentoMoto()

	if not seat then
		if velocidadeTravada and limiteVelocidadeStuds then
			local kmhAprox = math.floor(limiteVelocidadeStuds * 0.65 + 0.5)
			btnVelocidadeAcao.Text = "TETO SALVO (" .. kmhAprox .. ")"
			btnVelocidadeAcao.BackgroundColor3 = Color3.fromRGB(35, 145, 85)
		else
			btnVelocidadeAcao.Text = "ENTRE NA MOTO!"
			btnVelocidadeAcao.BackgroundColor3 = Color3.fromRGB(105, 40, 210)
		end
	elseif velocidadeTravada and limiteVelocidadeStuds then
		local kmhAprox = math.floor(limiteVelocidadeStuds * 0.65 + 0.5)
		btnVelocidadeAcao.Text = "TETO VEL (" .. kmhAprox .. ")"
		btnVelocidadeAcao.BackgroundColor3 = Color3.fromRGB(35, 175, 95)
	else
		btnVelocidadeAcao.Text = "LIMITAR VEL."
		btnVelocidadeAcao.BackgroundColor3 = Color3.fromRGB(120, 45, 240)
	end
end

local function pintarToggle(btn, label, ativo, corOff)
	btn.Text = label .. (ativo and ": ON" or ": OFF")
	btn.BackgroundColor3 = ativo and Color3.fromRGB(35, 165, 90) or corOff
end

local function sincronizarVisualPainel()
	for nome, b in pairs(botoesPerfil) do
		b.BackgroundColor3 = (perfilAtivo == nome) and Color3.fromRGB(115, 45, 235) or Color3.fromRGB(42, 30, 68)
	end

	pintarToggle(btnAtivarBotao, "ATIVAR BOTÃO", botaoAtivado, Color3.fromRGB(115, 45, 235))
	pintarToggle(btnAtivarControle, "BOTÃO CONTROLE", botaoControleAtivado, Color3.fromRGB(105, 42, 215))
	pintarToggle(btnAtivarRL, "BOTÃO RL", botaoRLAtivado, Color3.fromRGB(100, 40, 205))
	pintarToggle(btnAtivarVelocidade, "BOTÃO VELOCIDADE", botaoVelocidadeAtivado, Color3.fromRGB(95, 40, 195))

	btnFixarBotao.Text = botaoFixado and "FIXAR BOTÃO: SIM" or "FIXAR BOTÃO: NÃO"
	btnFixarBotao.BackgroundColor3 = botaoFixado and Color3.fromRGB(35, 165, 90) or Color3.fromRGB(45, 34, 70)
	local arrastavel = not botaoFixado
	btnAcao.Draggable = arrastavel
	btnControleAcao.Draggable = arrastavel
	btnRLAcao.Draggable = arrastavel
	btnVelocidadeAcao.Draggable = arrastavel

	pintarToggle(btnPontoEquilibrio, "PONTO EQUILÍBRIO", pontoEquilibrioAtivo, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnCorteSuave, "CORTE SUAVE", corteSuaveAtivo, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnGarupaEstavel, "GARUPA ESTÁVEL", garupaEstavelAtivo, Color3.fromRGB(45, 34, 70))

	pintarToggle(btnFiltroCarros, "FILTRO CARROS", filtroCarrosAtivo, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnFiltroGuias, "FILTRO GUIAS", filtroGuiasAtivo, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnFiltroPessoas, "FILTRO PESSOAS", filtroPessoasAtivo, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnBordaAlerta, "BORDA ALERTA", bordaAlertaAtiva, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnDistanciaDinamica, "DISTÂNCIA DINÂMICA", distanciaDinamicaAtiva, Color3.fromRGB(45, 34, 70))

	pintarToggle(btnTravarCamera, "TRAVAR CÂMERA", cameraTravada, Color3.fromRGB(65, 35, 120))
	pintarToggle(btnFovGrau, "FOV GRAU", fovGrauAtivo, Color3.fromRGB(45, 34, 70))
	pintarToggle(btnAntiTremor, "ANTI-TREMOR", antiTremorAtivo, Color3.fromRGB(45, 34, 70))

	btnFisicaPlayers.Text = semFisicaPlayers and "FÍSICA PLAYERS: OFF" or "FÍSICA PLAYERS: ON"
	btnFisicaPlayers.BackgroundColor3 = semFisicaPlayers and Color3.fromRGB(35, 165, 90) or Color3.fromRGB(58, 38, 105)

	pintarToggle(btnMostrarDinheiro, "MOSTRAR DINHEIRO", mostrarDinheiro, Color3.fromRGB(50, 42, 75))
	caixaDinheiro.Visible = mostrarDinheiro

	if anguloManualDeg then
		inputGrau.Text = tostring(math.floor(anguloManualDeg + 0.5))
		lblGrauManual.Text = "GRAU MANUAL: " .. math.floor(anguloManualDeg + 0.5) .. "°"
	else
		inputGrau.Text = ""
		lblGrauManual.Text = "GRAU MANUAL (AUTO):"
	end

	atualizarEstadoBotaoAcao()
	atualizarEstadoBotaoControle()
	atualizarEstadoBotaoRL()
	atualizarEstadoBotaoVelocidade()
end

local function atualizarVisualSlider()
	local pct = math.floor(sensibilidadeGiro * 100 + 0.5)
	lblSlider.Text = "GIRO / QUEBRÃO: " .. pct .. "%"
	sliderPreenchido.Size = UDim2.new(sensibilidadeGiro, 0, 1, 0)
	sliderKnob.Position = UDim2.new(sensibilidadeGiro, -10, 0.5, -10)

	if sensibilidadeGiro < 0.25 then
		lblStatusGiro.Text = "Modo: Bem Travado / Pesado"
		lblStatusGiro.TextColor3 = Color3.fromRGB(255, 150, 120)
	elseif sensibilidadeGiro < 0.65 then
		lblStatusGiro.Text = "Modo: Equilibrado"
		lblStatusGiro.TextColor3 = Color3.fromRGB(190, 175, 255)
	else
		lblStatusGiro.Text = "Modo: Bem Ligeiro / Quebrão"
		lblStatusGiro.TextColor3 = Color3.fromRGB(110, 245, 165)
	end
end

local function capturarEstadoAtual(nome)
	return {
		nome = nome,
		perfilAtivo = perfilAtivo,
		botaoAtivado = botaoAtivado,
		botaoControleAtivado = botaoControleAtivado,
		controleGrauAtivo = controleGrauAtivo,
		botaoRLAtivado = botaoRLAtivado,
		rlAtivo = rlAtivo,
		botaoFixado = botaoFixado,
		grauTravado = grauTravado,
		limiteAnguloGrau = limiteAnguloGrau,
		anguloManualDeg = anguloManualDeg,
		usarModoManual = usarModoManual,
		botaoVelocidadeAtivado = botaoVelocidadeAtivado,
		velocidadeTravada = velocidadeTravada,
		limiteVelocidadeStuds = limiteVelocidadeStuds,
		pontoEquilibrioAtivo = pontoEquilibrioAtivo,
		corteSuaveAtivo = corteSuaveAtivo,
		garupaEstavelAtivo = garupaEstavelAtivo,
		filtroCarrosAtivo = filtroCarrosAtivo,
		filtroGuiasAtivo = filtroGuiasAtivo,
		filtroPessoasAtivo = filtroPessoasAtivo,
		bordaAlertaAtiva = bordaAlertaAtiva,
		distanciaDinamicaAtiva = distanciaDinamicaAtiva,
		fovGrauAtivo = fovGrauAtivo,
		antiTremorAtivo = antiTremorAtivo,
		semFisicaPlayers = semFisicaPlayers,
		mostrarDinheiro = mostrarDinheiro,
		sensibilidadeGiro = sensibilidadeGiro,
		cameraTravada = cameraTravada,
		posicoes = {
			bolinha = serializarUDim2(bolinha.Position),
			painel = serializarUDim2(painel.Position),
			btnAcao = serializarUDim2(btnAcao.Position),
			btnControleAcao = serializarUDim2(btnControleAcao.Position),
			btnRLAcao = serializarUDim2(btnRLAcao.Position),
			btnVelocidadeAcao = serializarUDim2(btnVelocidadeAcao.Position),
			caixaDinheiro = serializarUDim2(caixaDinheiro.Position),
		},
	}
end

local function aplicarEstadoSalvo(cfg)
	if not cfg then return end

	perfilAtivo = PERFIS_GRAU[cfg.perfilAtivo] and cfg.perfilAtivo or "Rua"
	botaoAtivado = cfg.botaoAtivado == true
	botaoControleAtivado = cfg.botaoControleAtivado == true
	controleGrauAtivo = cfg.controleGrauAtivo == true
	botaoRLAtivado = cfg.botaoRLAtivado == true
	rlAtivo = cfg.rlAtivo == true
	botaoFixado = cfg.botaoFixado == true
	grauTravado = cfg.grauTravado == true
	limiteAnguloGrau = tonumber(cfg.limiteAnguloGrau)
	anguloManualDeg = tonumber(cfg.anguloManualDeg)
	usarModoManual = cfg.usarModoManual == true

	botaoVelocidadeAtivado = cfg.botaoVelocidadeAtivado == true
	velocidadeTravada = cfg.velocidadeTravada == true
	limiteVelocidadeStuds = tonumber(cfg.limiteVelocidadeStuds)

	pontoEquilibrioAtivo = cfg.pontoEquilibrioAtivo ~= false
	corteSuaveAtivo = cfg.corteSuaveAtivo ~= false
	garupaEstavelAtivo = cfg.garupaEstavelAtivo ~= false

	filtroCarrosAtivo = cfg.filtroCarrosAtivo == true
	filtroGuiasAtivo = cfg.filtroGuiasAtivo == true
	filtroPessoasAtivo = cfg.filtroPessoasAtivo == true
	bordaAlertaAtiva = cfg.bordaAlertaAtiva ~= false
	distanciaDinamicaAtiva = cfg.distanciaDinamicaAtiva ~= false

	fovGrauAtivo = cfg.fovGrauAtivo ~= false
	antiTremorAtivo = cfg.antiTremorAtivo ~= false

	semFisicaPlayers = cfg.semFisicaPlayers == true
	aplicarFisicaPlayers(semFisicaPlayers)

	mostrarDinheiro = cfg.mostrarDinheiro == true
	sensibilidadeGiro = math.clamp(tonumber(cfg.sensibilidadeGiro) or 0.55, 0, 1)

	if type(cfg.posicoes) == "table" then
		bolinha.Position = desserializarUDim2(cfg.posicoes.bolinha, UDim2.new(0.06, 0, 0.56, 0))
		painel.Position = desserializarUDim2(cfg.posicoes.painel, UDim2.new(0.5, -132, 0.5, -234))
		btnAcao.Position = desserializarUDim2(cfg.posicoes.btnAcao, UDim2.new(0.75, 0, 0.14, 0))
		btnControleAcao.Position = desserializarUDim2(cfg.posicoes.btnControleAcao, UDim2.new(0.75, 0, 0.22, 0))
		btnRLAcao.Position = desserializarUDim2(cfg.posicoes.btnRLAcao, UDim2.new(0.75, 0, 0.30, 0))
		btnVelocidadeAcao.Position = desserializarUDim2(cfg.posicoes.btnVelocidadeAcao, UDim2.new(0.75, 0, 0.38, 0))
		caixaDinheiro.Position = desserializarUDim2(cfg.posicoes.caixaDinheiro, UDim2.new(0.72, 0, 0.47, 0))
	end

	local desejaCamera = cfg.cameraTravada == true
	if desejaCamera and not cameraTravada then
		cameraTravada = ativarCameraTravada()
	elseif not desejaCamera and cameraTravada then
		desativarCameraTravada()
	end

	atualizarVisualSlider()
	sincronizarVisualPainel()
end

local function renderizarListaConfigs()
	for _, child in ipairs(listaConfigs:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end

	for idx, cfg in ipairs(configsSalvas) do
		local itemBtn = Instance.new("TextButton")
		itemBtn.Size = UDim2.new(1, -6, 0, 26)
		itemBtn.BackgroundColor3 = (configSelecionadaIndex == idx) and Color3.fromRGB(115, 45, 235) or Color3.fromRGB(34, 24, 56)
		itemBtn.ZIndex = 63
		itemBtn.Text = "  " .. tostring(cfg.nome or ("Configuração " .. idx))
		itemBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
		itemBtn.TextXAlignment = Enum.TextXAlignment.Left
		itemBtn.Font = Enum.Font.GothamBold
		itemBtn.TextSize = 10
		itemBtn.Parent = listaConfigs
		Instance.new("UICorner", itemBtn).CornerRadius = UDim.new(0, 6)

		registrarConexao(itemBtn.MouseButton1Click:Connect(function()
			configSelecionadaIndex = idx
			modoRenomearAtivo = false
			renderizarListaConfigs()
		end))
	end

	listaConfigs.CanvasSize = UDim2.new(0, 0, 0, (#configsSalvas * 30) + 4)
end

local function aplicarGrauManualTexto()
	local limpo = string.gsub(inputGrau.Text or "", "[^%d%.%-]", "")
	local num = tonumber(limpo)
	if num then
		num = math.clamp(num, 5, 105)
		anguloManualDeg = num
		usarModoManual = true
		limiteAnguloGrau = math.rad(num)
		grauTravado = true
		inputGrau.Text = tostring(math.floor(num + 0.5))
		lblGrauManual.Text = "GRAU MANUAL: " .. math.floor(num + 0.5) .. "°"
	else
		anguloManualDeg = nil
		usarModoManual = false
		limiteAnguloGrau = nil
		grauTravado = false
		inputGrau.Text = ""
		lblGrauManual.Text = "GRAU MANUAL (AUTO):"
	end
	atualizarEstadoBotaoAcao()
end

registrarConexao(inputGrau.FocusLost:Connect(aplicarGrauManualTexto))

local function atualizarSliderPorX(inputX)
	local posX = sliderTrilha.AbsolutePosition.X
	local tamX = math.max(sliderTrilha.AbsoluteSize.X, 1)
	sensibilidadeGiro = math.clamp((inputX - posX) / tamX, 0, 1)
	atualizarVisualSlider()
end

registrarConexao(sliderTrilha.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		arrastandoSlider = true
		painel.Draggable = false
		atualizarSliderPorX(input.Position.X)
	end
end))

registrarConexao(sliderKnob.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		arrastandoSlider = true
		painel.Draggable = false
		atualizarSliderPorX(input.Position.X)
	end
end))

registrarConexao(UserInputService.InputChanged:Connect(function(input)
	if not arrastandoSlider then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		atualizarSliderPorX(input.Position.X)
	end
end))

registrarConexao(UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		if arrastandoSlider then
			arrastandoSlider = false
			painel.Draggable = true
		end
	end
end))

registrarConexao(btnSetinhaLateral.MouseButton1Click:Connect(function()
	painelLateralAberto = not painelLateralAberto
	painelLateral.Visible = painelLateralAberto
	btnSetinhaLateral.Text = painelLateralAberto and "◀" or "▶"
	if painelLateralAberto then
		renderizarListaConfigs()
	end
end))

registrarConexao(btnSalvarConfig.MouseButton1Click:Connect(function()
	if not inputNomeConfig.Visible then
		modoRenomearAtivo = false
		inputNomeConfig.Visible = true
		inputNomeConfig.Text = "Configuração " .. tostring(#configsSalvas + 1)
		inputNomeConfig:CaptureFocus()
		return
	end

	local nomeDigitado = string.gsub(inputNomeConfig.Text or "", "^%s*(.-)%s*$", "%1")
	if nomeDigitado == "" then
		nomeDigitado = "Configuração " .. tostring(#configsSalvas + 1)
	end

	local novoEstado = capturarEstadoAtual(nomeDigitado)
	table.insert(configsSalvas, novoEstado)
	configSelecionadaIndex = #configsSalvas
	inputNomeConfig.Text = ""
	inputNomeConfig.Visible = false
	salvarConfigsEmDisco()
	renderizarListaConfigs()
end))

registrarConexao(inputNomeConfig.FocusLost:Connect(function(enterPressed)
	if not inputNomeConfig.Visible then return end
	local nomeDigitado = string.gsub(inputNomeConfig.Text or "", "^%s*(.-)%s*$", "%1")
	if nomeDigitado == "" then return end

	if modoRenomearAtivo and configSelecionadaIndex and configsSalvas[configSelecionadaIndex] then
		configsSalvas[configSelecionadaIndex].nome = nomeDigitado
		modoRenomearAtivo = false
		inputNomeConfig.Text = ""
		inputNomeConfig.Visible = false
		salvarConfigsEmDisco()
		renderizarListaConfigs()
	elseif enterPressed then
		local novoEstado = capturarEstadoAtual(nomeDigitado)
		table.insert(configsSalvas, novoEstado)
		configSelecionadaIndex = #configsSalvas
		inputNomeConfig.Text = ""
		inputNomeConfig.Visible = false
		salvarConfigsEmDisco()
		renderizarListaConfigs()
	end
end))

registrarConexao(btnAplicarConfig.MouseButton1Click:Connect(function()
	if not configSelecionadaIndex or not configsSalvas[configSelecionadaIndex] then return end
	aplicarEstadoSalvo(configsSalvas[configSelecionadaIndex])
end))

registrarConexao(btnRenomearConfig.MouseButton1Click:Connect(function()
	if not configSelecionadaIndex or not configsSalvas[configSelecionadaIndex] then return end
	modoRenomearAtivo = true
	inputNomeConfig.Visible = true
	inputNomeConfig.Text = tostring(configsSalvas[configSelecionadaIndex].nome or "")
	inputNomeConfig:CaptureFocus()
end))

registrarConexao(btnApagarConfig.MouseButton1Click:Connect(function()
	if not configSelecionadaIndex or not configsSalvas[configSelecionadaIndex] then return end
	table.remove(configsSalvas, configSelecionadaIndex)
	if #configsSalvas == 0 then
		configSelecionadaIndex = nil
	elseif configSelecionadaIndex > #configsSalvas then
		configSelecionadaIndex = #configsSalvas
	end
	modoRenomearAtivo = false
	inputNomeConfig.Visible = false
	salvarConfigsEmDisco()
	renderizarListaConfigs()
end))

for nomePerfil, b in pairs(botoesPerfil) do
	registrarConexao(b.MouseButton1Click:Connect(function()
		perfilAtivo = nomePerfil
		local p = PERFIS_GRAU[nomePerfil]
		if p then
			anguloManualDeg = p.angulo
			usarModoManual = true
			limiteAnguloGrau = math.rad(p.angulo)
		end
		sincronizarVisualPainel()
	end))
end

atualizarVisualSlider()
renderizarListaConfigs()
sincronizarVisualPainel()

registrarConexao(bolinha.MouseButton1Click:Connect(function()
	painelAberto = not painelAberto
	painel.Visible = painelAberto
end))

registrarConexao(btnDesligarScript.MouseButton1Click:Connect(function()
	encerrarScriptCompletamente()
end))

registrarConexao(btnAtivarBotao.MouseButton1Click:Connect(function()
	botaoAtivado = not botaoAtivado
	if not botaoAtivado and not usarModoManual then
		grauTravado = false
		limiteAnguloGrau = nil
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnAtivarControle.MouseButton1Click:Connect(function()
	botaoControleAtivado = not botaoControleAtivado
	if not botaoControleAtivado then
		controleGrauAtivo = false
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnControleAcao.MouseButton1Click:Connect(function()
	controleGrauAtivo = not controleGrauAtivo
	atualizarEstadoBotaoControle()
end))

registrarConexao(btnAtivarRL.MouseButton1Click:Connect(function()
	botaoRLAtivado = not botaoRLAtivado
	if not botaoRLAtivado then
		rlAtivo = false
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnRLAcao.MouseButton1Click:Connect(function()
	rlAtivo = not rlAtivo
	atualizarEstadoBotaoRL()
end))

registrarConexao(btnAtivarVelocidade.MouseButton1Click:Connect(function()
	botaoVelocidadeAtivado = not botaoVelocidadeAtivado
	if not botaoVelocidadeAtivado then
		velocidadeTravada = false
		limiteVelocidadeStuds = nil
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnFixarBotao.MouseButton1Click:Connect(function()
	botaoFixado = not botaoFixado
	sincronizarVisualPainel()
end))

registrarConexao(btnPontoEquilibrio.MouseButton1Click:Connect(function()
	pontoEquilibrioAtivo = not pontoEquilibrioAtivo
	sincronizarVisualPainel()
end))

registrarConexao(btnCorteSuave.MouseButton1Click:Connect(function()
	corteSuaveAtivo = not corteSuaveAtivo
	sincronizarVisualPainel()
end))

registrarConexao(btnGarupaEstavel.MouseButton1Click:Connect(function()
	garupaEstavelAtivo = not garupaEstavelAtivo
	sincronizarVisualPainel()
end))

registrarConexao(btnFiltroCarros.MouseButton1Click:Connect(function()
	filtroCarrosAtivo = not filtroCarrosAtivo
	sincronizarVisualPainel()
end))

registrarConexao(btnFiltroGuias.MouseButton1Click:Connect(function()
	filtroGuiasAtivo = not filtroGuiasAtivo
	sincronizarVisualPainel()
end))

registrarConexao(btnFiltroPessoas.MouseButton1Click:Connect(function()
	filtroPessoasAtivo = not filtroPessoasAtivo
	sincronizarVisualPainel()
end))

registrarConexao(btnBordaAlerta.MouseButton1Click:Connect(function()
	bordaAlertaAtiva = not bordaAlertaAtiva
	if not bordaAlertaAtiva then
		bolinhaStroke.Color = Color3.fromRGB(155, 75, 255)
		painelStroke.Color = Color3.fromRGB(145, 65, 255)
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnDistanciaDinamica.MouseButton1Click:Connect(function()
	distanciaDinamicaAtiva = not distanciaDinamicaAtiva
	sincronizarVisualPainel()
end))

registrarConexao(btnTravarCamera.MouseButton1Click:Connect(function()
	if not cameraTravada then
		if ativarCameraTravada() then
			cameraTravada = true
		end
	else
		desativarCameraTravada()
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnFovGrau.MouseButton1Click:Connect(function()
	fovGrauAtivo = not fovGrauAtivo
	if not fovGrauAtivo and workspace.CurrentCamera and not cameraTravada then
		workspace.CurrentCamera.FieldOfView = fovOriginal
	end
	sincronizarVisualPainel()
end))

registrarConexao(btnAntiTremor.MouseButton1Click:Connect(function()
	antiTremorAtivo = not antiTremorAtivo
	ultimoCFrameCamera = nil
	sincronizarVisualPainel()
end))

registrarConexao(btnFisicaPlayers.MouseButton1Click:Connect(function()
	semFisicaPlayers = not semFisicaPlayers
	aplicarFisicaPlayers(semFisicaPlayers)
	sincronizarVisualPainel()
end))

registrarConexao(btnMostrarDinheiro.MouseButton1Click:Connect(function()
	mostrarDinheiro = not mostrarDinheiro
	sincronizarVisualPainel()
end))

registrarConexao(btnAcao.MouseButton1Click:Connect(function()
	local seat = getAssentoMoto()
	if not seat then
		atualizarEstadoBotaoAcao()
		return
	end

	if not grauTravado then
		if usarModoManual and anguloManualDeg then
			limiteAnguloGrau = math.rad(anguloManualDeg)
		else
			local anguloAtual = getAnguloEmpinada(seat)
			limiteAnguloGrau = math.clamp(anguloAtual, math.rad(12), math.rad(105))
		end
		grauTravado = true
	else
		grauTravado = false
		limiteAnguloGrau = nil
		usarModoManual = false
	end

	atualizarEstadoBotaoAcao()
end))

registrarConexao(btnVelocidadeAcao.MouseButton1Click:Connect(function()
	local seat = getAssentoMoto()
	if not seat then
		atualizarEstadoBotaoVelocidade()
		return
	end

	if not velocidadeTravada then
		local velAtual = seat.AssemblyLinearVelocity
		local velHorizontal = Vector3.new(velAtual.X, 0, velAtual.Z).Magnitude
		limiteVelocidadeStuds = math.max(velHorizontal, 4)
		velocidadeTravada = true
	else
		velocidadeTravada = false
		limiteVelocidadeStuds = nil
	end

	atualizarEstadoBotaoVelocidade()
end))

task.spawn(function()
	while not scriptEncerrado do
		if mostrarDinheiro then
			local stat = encontrarStatDinheiro()
			if stat then
				local atual = tonumber(stat.Value) or 0
				local diferenca = ""
				if ultimoValorDinheiro and atual > ultimoValorDinheiro then
					diferenca = " (+" .. formatarNumero(atual - ultimoValorDinheiro) .. ")"
					lblDinheiroValor.TextColor3 = Color3.fromRGB(145, 255, 110)
				else
					lblDinheiroValor.TextColor3 = Color3.fromRGB(115, 255, 160)
				end
				ultimoValorDinheiro = atual
				lblDinheiroTitulo.Text = string.upper(stat.Name) .. " (ARRASTAR)"
				lblDinheiroValor.Text = "R$ " .. formatarNumero(atual) .. diferenca
			else
				lblDinheiroTitulo.Text = "DINHEIRO (ARRASTAR)"
				lblDinheiroValor.Text = "Buscando..."
			end
		end
		task.wait(0.25)
	end
end)

-- Física limpa: controle de RL (frente/costas) + giro/quebão + trava de grau + limite de velocidade
registrarConexao(RunService.Stepped:Connect(function()
	if scriptEncerrado then return end

	atualizarEstadoBotaoAcao()
	atualizarEstadoBotaoControle()
	atualizarEstadoBotaoRL()
	atualizarEstadoBotaoVelocidade()
	local temPerigoSensor = atualizarSensorProximidadeChao()

	if bordaAlertaAtiva then
		local corAlerta = temPerigoSensor and Color3.fromRGB(255, 75, 75) or Color3.fromRGB(155, 75, 255)
		bolinhaStroke.Color = corAlerta
		painelStroke.Color = temPerigoSensor and Color3.fromRGB(235, 65, 65) or Color3.fromRGB(145, 65, 255)
	end

	if semFisicaPlayers then
		aplicarFisicaPlayers(true)
	end

	local seat = getAssentoMoto()
	if not seat or seat.Anchored then return end

	local perfil = PERFIS_GRAU[perfilAtivo] or PERFIS_GRAU.Rua
	local localAngVel = seat.CFrame:VectorToObjectSpace(seat.AssemblyAngularVelocity)
	local novoX = localAngVel.X
	local novoY = localAngVel.Y
	local novoZ = localAngVel.Z
	local modificouAngular = false

	local lateral = getInputLateral()
	local temComandoLateral = math.abs(lateral) > 0.05

	if temComandoLateral then
		local impulsoQuebrao = lateral * (0.35 + sensibilidadeGiro * 1.15)
		novoY = math.clamp(novoY - (impulsoQuebrao * 0.35), -3.5, 3.5)
		novoZ = math.clamp(novoZ - (impulsoQuebrao * 0.25), -2.5, 2.5)
		modificouAngular = true
	end

	if controleGrauAtivo and temComandoLateral then
		local anguloAbs = math.abs(getAnguloEmpinada(seat))
		if anguloAbs >= math.rad(25) then
			novoY = math.clamp(-lateral * (0.7 + sensibilidadeGiro * 1.4), -3.2, 3.2)
			novoZ = novoZ * 0.65
			modificouAngular = true
		end
	end

	-- Controle de RL: amortece e segura o movimento de frente e costas (eixo X local) no ponto do grau
	if rlAtivo then
		local anguloEmpinada = getAnguloEmpinada(seat)
		local estabilidade = 0.45 + ((1 - sensibilidadeGiro) * 0.35)
		novoX = novoX * estabilidade

		if anguloEmpinada > math.rad(15) and novoX > 0.45 then
			novoX = novoX * 0.55
		elseif anguloEmpinada < math.rad(-10) and novoX < -0.45 then
			novoX = novoX * 0.55
		end

		modificouAngular = true
	end

	-- Garupa estável (compensação leve de rolagem lateral quando montado)
	if garupaEstavelAtivo then
		novoZ = novoZ * 0.92
		modificouAngular = true
	end

	if grauTravado and limiteAnguloGrau then
		local anguloAtual = getAnguloEmpinada(seat)
		local empinandoParaLimite = (anguloAtual >= limiteAnguloGrau and novoX > 0)
			or (anguloAtual <= -limiteAnguloGrau and novoX < 0)

		if empinandoParaLimite then
			local excesso = math.abs(anguloAtual) - limiteAnguloGrau
			local sinalX = (novoX > 0) and 1 or -1
			if corteSuaveAtivo then
				novoX = excesso > math.rad(1.5) and (-sinalX * math.min(excesso * 8.5, 2.4)) or (novoX * 0.35)
			else
				novoX = excesso > math.rad(1.5) and (-sinalX * math.min(excesso * 10, 3.0)) or 0
			end
			modificouAngular = true
		elseif pontoEquilibrioAtivo and math.abs(anguloAtual) > math.rad(12) then
			local diffAlvo = limiteAnguloGrau - math.abs(anguloAtual)
			if math.abs(diffAlvo) < math.rad(12) then
				novoX = novoX + math.clamp(diffAlvo * 1.4, -0.35, 0.35)
				modificouAngular = true
			end
		end
	end

	if modificouAngular then
		novoX = math.clamp(novoX, -4, 4)
		novoY = math.clamp(novoY, -4, 4)
		novoZ = math.clamp(novoZ, -4, 4)
		seat.AssemblyAngularVelocity = seat.CFrame:VectorToWorldSpace(Vector3.new(novoX, novoY, novoZ))
	end

	if botaoVelocidadeAtivado and velocidadeTravada and limiteVelocidadeStuds then
		local velAtual = seat.AssemblyLinearVelocity
		local velHoriz = Vector3.new(velAtual.X, 0, velAtual.Z)
		local velMag = velHoriz.Magnitude
		if velMag > limiteVelocidadeStuds and velMag > 0.05 then
			local novaVelHoriz = velHoriz.Unit * limiteVelocidadeStuds
			seat.AssemblyLinearVelocity = Vector3.new(novaVelHoriz.X, velAtual.Y, novaVelHoriz.Z)
		end
	end

	-- Câmera: FOV reativo ao grau (sem mexer em textura do chão) + anti-tremor leve
	local cam = workspace.CurrentCamera
	if cam and not cameraTravada then
		if fovGrauAtivo then
			local angGrau = math.deg(math.abs(getAnguloEmpinada(seat)))
			local fator = math.clamp((angGrau - 10) / math.max(perfil.angulo, 1), 0, 1)
			local alvoFov = fovOriginal + (perfil.fovBoost * fator)
			cam.FieldOfView = cam.FieldOfView + (alvoFov - cam.FieldOfView) * 0.14
		end

		if antiTremorAtivo and ultimoCFrameCamera then
			local diffPos = (cam.CFrame.Position - ultimoCFrameCamera.Position).Magnitude
			if diffPos > 0.04 and diffPos < 1.2 then
				cam.CFrame = ultimoCFrameCamera:Lerp(cam.CFrame, 0.82)
			end
		end
		ultimoCFrameCamera = cam.CFrame
	end
end))
