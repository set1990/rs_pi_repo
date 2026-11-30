import socket
import threading

# --- KONFIGURACJA ---
# Wpisz tutaj lokalny adres IP swojego telefonu (np. z ustawień Wi-Fi)
FLUTTER_IP = "192.168.1.64"
LOCAL_PORT = 8889  # Port, na którym Python nasłuchuje odpowiedzi z aplikacji
FLUTTER_PORT = 8888  # Port, na którym Twoja aplikacja Flutter czeka na pakiety


def receive_messages():
    """Wątek odpowiedzialny za ciągłe odbieranie pakietów UDP z aplikacji Flutter."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(('0.0.0.0', LOCAL_PORT))
    print(f"[NASŁUCH] Python słucha odpowiedzi na porcie {LOCAL_PORT}...\n")

    while True:
        try:
            data, addr = sock.recvfrom(1024)
            message = data.decode('utf-8').strip()
            print(f"\n[ODEBRANO Z APP] '{message}' (od IP: {addr[0]})")
            print("Wpisz komendę ('1' żeby zadzwonić) lub 'exit': ", end="", flush=True)
        except Exception as e:
            print(f"Błąd nasłuchu: {e}")
            break


def main():
    global FLUTTER_IP

    # Uruchomienie nasłuchu w osobnym tle (wątku)
    listener_thread = threading.Thread(target=receive_messages, daemon=True)
    listener_thread.start()

    # Tworzenie gniazda do wysyłania pakietów do aplikacji
    send_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    print("========================================")
    print("      SYMULATOR DOMOFONU (PYTHON)       ")
    print("========================================")
    print(f"Aktualny IP docelowy telefonu: {FLUTTER_IP}")
    print("Dostępne komendy:")
    print("  [ 1 ]        -> Wyślij 'RING_START' (Symuluj dzwonienie)")
    print("  ip <adres>   -> Zmień IP telefonu (np. ip 192.168.1.64)")
    print("  exit         -> Zamknij program")
    print("----------------------------------------\n")

    while True:
        try:
            cmd = input("Wpisz komendę: ").strip()

            if cmd == '1':
                message = "RING_START"
                send_sock.sendto(message.encode('utf-8'), (FLUTTER_IP, FLUTTER_PORT))
                print(f"[WYSŁANO] '{message}' -> do telefonu {FLUTTER_IP}:{FLUTTER_PORT}")

            elif cmd.startswith('ip '):
                parts = cmd.split(' ')
                if len(parts) > 1:
                    FLUTTER_IP = parts[1]
                    print(f"[USTAWIENIA] Zmieniono docelowy IP na: {FLUTTER_IP}")
                else:
                    print("Podaj poprawny adres IP, np. ip 192.168.1.15")

            elif cmd == 'exit':
                print("Zamykanie symulatora...")
                break
            elif cmd == '':
                continue
            else:
                print("Nieznana komenda. Wciśnij '1' aby zadzwonić.")
        except KeyboardInterrupt:
            print("\nZamykanie...")
            break


if __name__ == '__main__':
    main()
