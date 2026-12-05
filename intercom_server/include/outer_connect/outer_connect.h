/**
 * @file outer_connect.h
 * @brief
 * @details
 */

#ifndef OUTER_CONNECT_H
#define OUTER_CONNECT_H

#include <iostream>
#include <thread>
#include <atomic>

class OuterConnect
{
public:
	static constexpr const char* HANDSHAKE  = "CMD_HANDSHAKE";
	static constexpr const char* ACCEPT     = "CMD_ACCEPT";
	static constexpr const char* RING_START = "CMD_RING_START";
	static constexpr const char* REJECT     = "CMD_REJECT";
	static constexpr const char* OPEN       = "CMD_OPEN";
	static constexpr const char* END        = "CMD_END";
	static OuterConnect waitForConnectionRequest(uint16_t port);
	static void requestStop();
	OuterConnect(const OuterConnect&) = delete;
	OuterConnect& operator=(const OuterConnect&) = delete;
	OuterConnect(OuterConnect&& other) noexcept;
	OuterConnect& operator=(OuterConnect&& other) noexcept;
	~OuterConnect();

	std::string receiveData();
	void sendData(const std::string data);
	bool check_socket();
private:
	class EndPiont {
		friend class OuterConnect;

	private:
	    int server_fd = -1;
	    int stop_fd = -1;
	    int client_num = 0;
	    int port_base = 0;
	    sockaddr_in client_addr_temp{};
	    static inline std::atomic<int> g_stop_fd{-1};

	public:
	    explicit EndPiont(uint16_t port);
	    ~EndPiont();
	    EndPiont(const EndPiont&) = delete;
	    EndPiont& operator=(const EndPiont&) = delete;
	    EndPiont(EndPiont&& other) noexcept;
	    EndPiont& operator=(EndPiont&& other) noexcept;
	    int acceptClient();
	};

    explicit OuterConnect(int client_port_in, sockaddr_in client_addr, int stop_dsc);
	int client_port = -1;
	int client_fd = -1;
	int stop_fd = -1;
    sockaddr_in client_addr;
    socklen_t client_len;
};

#endif /* OUTER_CONNECT_H  */
