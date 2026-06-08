# Tabu

Aplicativo Flutter para monitoramento de temperatura e umidade e controle de
iluminacao por toque ou comando de voz.

## Funcionalidades

- Exibe temperatura e umidade recebidas de um dispositivo na rede local.
- Liga e desliga a iluminacao pela interface.
- Reconhece a palavra de ativacao "Tabu" e comandos de voz em portugues.
- Disponibiliza interface escura com indicadores visuais de estado.

## Requisitos

- Flutter 3.35 ou superior
- Dart 3.9 ou superior
- Dispositivo ou emulador com acesso ao microfone
- Servidor local compativel com os endpoints usados pelo aplicativo

## Configuracao

O endereco do servidor esta definido em `lib/main.dart`:

```dart
static const String _baseUrl = 'http://10.209.248.32';
```

Altere esse valor para o IP do dispositivo que oferece os endpoints:

- `GET /clima`
- `GET /voz?cmd=ligar`
- `GET /voz?cmd=desligar`

## Executando

```bash
flutter pub get
flutter run
```

## Verificacao

```bash
flutter analyze
flutter test
```
