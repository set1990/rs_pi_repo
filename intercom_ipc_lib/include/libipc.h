#ifndef LIBIPC_H
#define LIBIPC_H

#include <iostream>
#include <string>
#include <functional>
#include <cstdint>
#include <atomic>
#include <thread>
#include <map>
#include <mutex>
#include <condition_variable>
#include <vector>
#include <sys/un.h>
#include <sys/socket.h>

constexpr std::size_t PAYLOAD_SIZE       = 8;
constexpr std::uint8_t NUMBER_RING       = 0;
constexpr std::uint8_t NUMBER_PIN_INPUT  = 1;
constexpr std::uint8_t NUMBER_PIN_OTPUT0 = 2;
constexpr std::uint8_t NUMBER_PIN_OTPUT1 = 3;
constexpr std::uint8_t NUMBER_PIN_OTPUT2 = 4;

enum class msg_type : uint8_t
{
	EMPTY,
	CONNECT,
	CALL_REQ,
	REQ_ACCEPT,
	REQ_REJECT,
	ACTION,
	CALL_END
};

struct msg_package
{
	msg_type type;
	char payload[PAYLOAD_SIZE];
};

class IpcConnectorSerwer
{
public:
	IpcConnectorSerwer();
	~IpcConnectorSerwer();
	void run_msg_handler(std::function<msg_package(msg_package&)> callback_for_connect);
	void send_to_clients(msg_package msg);
	msg_package wait_for_answer(uint8_t expect_number);
	void notify_answer(msg_package answer);
	void stop();
private:
	std::map<std::uint8_t, std::vector<sockaddr_un>> clients_map;
	int server_fd = -1;
	int stop_fd = -1;
	bool error = false;
	std::mutex mtx;
	std::condition_variable cv;
	msg_package answer {};
	std::atomic<bool> stopping{false};
	std::thread worker;
};

class IpcConnectorClient
{
public:
	IpcConnectorClient();
	~IpcConnectorClient();
	static void clients_stop();
	msg_package send_msg(msg_package&);
	msg_package wait_for_msg();
private:
	int client_fd;
	bool error = false;
	std::string client_path;
	sockaddr_un server_addr{};
	static inline std::atomic<int> stop_fd{-1};
};



#endif /* LIBIPC_H  */
